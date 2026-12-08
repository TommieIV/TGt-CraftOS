local protocol="tgt.stone.cal.v1"
local lava={colors.white,colors.magenta,colors.yellow,colors.pink,colors.lightGray,colors.purple,colors.brown,colors.red}
local water={colors.orange,colors.lightBlue,colors.lime,colors.gray,colors.cyan,colors.blue,colors.green,colors.black}
local gate={colors.white,colors.orange,colors.magenta,colors.lightBlue,colors.yellow,colors.lime,colors.pink,colors.gray}
local path="stone.cfg"
local cfg={pulse=0.2,beltRPM=32,chambers={}}
for i=1,8 do cfg.chambers[i]={rpm=16,extend=1,retract=1,offset=3,formation=3,drain=3,drop=1} end
if fs.exists(path) then local f=fs.open(path,"r"); local d=textutils.unserialize(f.readAll()); f.close(); if type(d)=="table" and type(d.chambers)=="table" then cfg=d end end
local newHomeOffset=cfg.homeOffset==nil
cfg.homeOffset=cfg.homeOffset or 0.5
cfg.feRun=cfg.feRun or 10; cfg.beltRun=cfg.beltRun or 10; cfg.beltAccel=cfg.beltAccel or 3; cfg.beltDecel=cfg.beltDecel or 3
local function save() local f=assert(fs.open(path..".tmp","w")); f.write(textutils.serialize(cfg)); f.close(); if fs.exists(path) then fs.delete(path) end; fs.move(path..".tmp",path) end
if newHomeOffset then save() end
local floorMask=0
for _,c in ipairs(gate) do floorMask=colors.combine(floorMask,c) end
local leftMask=colors.subtract(colors.combine(rs.getBundledOutput("left"),floorMask),colors.cyan)
rs.setBundledOutput("left",leftMask); rs.setBundledOutput("right",0)
local motors={}
for i=1,9 do motors[i]=assert(peripheral.wrap("electric_motor_"..(i+2)),"Missing motor "..(i+2)) end
local function stop() for i=1,9 do pcall(motors[i].stop) end end
stop()
local function output(side,c,on)
 local mask=side=="left" and leftMask or rs.getBundledOutput(side)
 local nextMask=on and colors.combine(mask,c) or colors.subtract(mask,c)
 if side=="left" then leftMask=nextMask end
 if nextMask~=rs.getBundledOutput(side) then rs.setBundledOutput(side,nextMask) end
end
rs.setBundledOutput("right",0)
local modem
for _,n in ipairs(peripheral.getNames()) do if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then modem=n; break end end
assert(modem,"Wireless modem required"); rednet.open(modem)
local beltRunning=false
local beltSpeed=0
local beltTarget=0
local beltRamp=nil
local beltDeadline=nil
local feDeadline=nil
local feAuto=false
local emergency=false
local busy=true
local homed=false
local phase="Startup homing"
local latched=false
local job=nil
local maintenanceRequested=false
local parked=false
local confirmUntil=0
local notice="Verify buckets and floors before testing"
local logs={}
local function log(msg)
 local line=textutils.formatTime(os.time(),true).." "..msg
 logs[#logs+1]=line; if #logs>100 then table.remove(logs,1) end
 pcall(function() local f=assert(fs.open("stone.log","a")); f.writeLine(tostring(os.epoch("utc")).." "..line); f.close() end)
end
log("Calibration started: floors closed")
local function status()
 local function count(n) local ok,l=pcall(peripheral.call,n,"list"); if not ok then return "?" end; local total=0; for _,v in pairs(l) do total=total+v.count end; return total end
 return {kind="status",cfg=cfg,busy=busy,phase=phase,latched=latched,beltRunning=beltRunning,beltSpeed=beltSpeed,beltTarget=beltTarget,beltRemaining=beltDeadline and math.max(0,math.ceil((beltDeadline-os.epoch("utc"))/1000)) or 0,feOn=colors.test(leftMask,colors.cyan),feRemaining=feDeadline and math.max(0,math.ceil((feDeadline-os.epoch("utc"))/1000)) or 0,notice=notice,left=rs.getBundledOutput("left"),hopper=count("minecraft:hopper_4"),barrel=count("sophisticatedstorage:barrel_1")}
end
local function setting(d,i,k)
 if k=="pulse" or k=="beltRPM" or k=="beltAccel" or k=="beltDecel" or k=="beltRun" or k=="feRun" then return d[k] end
 return d.chambers[i][k]
end
local function closeFloors() output("left",floorMask,true) end
local function waitSafe(seconds)
 local deadline=os.epoch("utc")+seconds*1000
 while os.epoch("utc")<deadline do assert(not emergency and not latched,"ESTOP"); sleep(0.05) end
 assert(not emergency and not latched,"ESTOP")
end
local fluid={}
for i=1,8 do fluid[i]={lava="unknown",water="unknown"} end
local function trackedPulse(i,k,target)
 local color=k=="lava" and lava[i] or water[i]
 fluid[i][k]="unknown"; output("right",color,true); waitSafe(cfg.pulse); output("right",color,false); fluid[i][k]=target
end
local function targetBelt(v,seconds)
 beltTarget=v; beltRamp={from=beltSpeed,start=os.epoch("utc"),duration=seconds*1000}; beltRunning=v~=0 or beltSpeed~=0
end
local function beltWorker()
 while true do
  if feDeadline and os.epoch("utc")>=feDeadline then feDeadline=nil; feAuto=false; output("left",colors.cyan,false); log("FE run-on complete") end
  if beltDeadline and os.epoch("utc")>=beltDeadline then beltDeadline=nil; targetBelt(0,cfg.beltDecel) end
  if beltRamp and not latched and not emergency then
   local r=beltRamp; local t=r.duration==0 and 1 or math.min(1,(os.epoch("utc")-r.start)/r.duration)
   local v=math.floor(r.from+(beltTarget-r.from)*t+0.5)
   if v~=beltSpeed or t==1 then if v==0 then motors[9].stop() else motors[9].setSpeed(v) end; beltSpeed=v end
   if latched or emergency then motors[9].stop(); beltSpeed=0; beltTarget=0; beltRamp=nil; beltRunning=false
   elseif beltRamp==r and t==1 then beltRamp=nil; beltRunning=beltSpeed~=0; if beltSpeed==0 and feAuto then feDeadline=os.epoch("utc")+cfg.feRun*1000; log("FE run-on "..cfg.feRun.."s") end; log("Belt ramp complete "..beltSpeed) end
  end
  sleep(0.2)
 end
end
local function staggerDrills(direction,field,label)
 assert(type(cfg.homeOffset)=="number" and cfg.homeOffset>=0 and cfg.homeOffset<=30,"Invalid homeOffset (0-30s)")
 local active={}; local nextIndex=1; local nextStart=os.epoch("utc"); local remaining=8
 while remaining>0 do
  waitSafe(0)
  for i=1,8 do if active[i] and os.epoch("utc")>=active[i] then motors[i].stop(); active[i]=nil; remaining=remaining-1; waitSafe(0); log(label.." C"..i.." stopped") end end
  if nextIndex<=8 and os.epoch("utc")>=nextStart then
   local i=nextIndex; local c=cfg.chambers[i]; phase=label.." "..i.."/8"; log(phase.." RPM "..(direction*c.rpm).." time "..c[field]); waitSafe(0)
   motors[i].setSpeed(direction*c.rpm); active[i]=os.epoch("utc")+c[field]*1000; nextStart=os.epoch("utc")+cfg.homeOffset*1000; nextIndex=i+1
  else if remaining>0 then waitSafe(0.05) end end
 end
 waitSafe(0)
end
local function homeDrills()
 homed=false; closeFloors(); rs.setBundledOutput("right",0)
 for i=1,8 do local c=cfg.chambers[i]; assert(type(c.rpm)=="number" and math.abs(c.rpm)>0 and math.abs(c.rpm)<=256 and type(c.retract)=="number" and c.retract>=0.1 and c.retract<=30,"Invalid homing settings C"..i) end
 staggerDrills(-1,"retract","Homing")
 homed=true; phase="Idle"; notice="Homing complete; verify buckets"; log(notice)
end
local function run(m)
 local i=m.i
 assert(type(i)=="number" and i%1==0 and i>=1 and i<=8,"Invalid cylinder")
 local c=cfg.chambers[i]; local a=m.action
 if a=="reset_stop" then for n=1,8 do fluid[n]={lava="unknown",water="unknown"} end; latched=false; if not homed then homeDrills() end; phase="Idle"; return
 elseif a=="cycle" then
  assert(not latched,"Reset ESTOP first")
  local function stage(name) assert(not emergency and not latched,"ESTOP"); phase=name; log("C"..i.." "..name) end
  fluid[i]={lava="in",water="in"}
  stage("Close floor"); output("left",gate[i],true); waitSafe(0.5)
  stage("Lava out"); trackedPulse(i,"lava","out"); waitSafe(c.offset)
  stage("Water out"); trackedPulse(i,"water","out"); waitSafe(c.formation)
  stage("Lava retrieve"); trackedPulse(i,"lava","in"); waitSafe(0.5)
  stage("Water retrieve"); trackedPulse(i,"water","in"); waitSafe(c.drain)
  stage("Extending"); motors[i].setSpeed(c.rpm); waitSafe(c.extend); motors[i].stop()
  stage("Retracting"); motors[i].setSpeed(-c.rpm); waitSafe(c.retract); motors[i].stop()
  stage("Belt starting"); assert(cfg.beltRPM~=0,"Belt RPM must not be zero"); feDeadline=nil; feAuto=true; output("left",colors.cyan,true); beltDeadline=nil; targetBelt(cfg.beltRPM,cfg.beltAccel); local limit=os.epoch("utc")+1000*(cfg.beltAccel+5); while beltRamp or beltSpeed~=cfg.beltRPM do assert(os.epoch("utc")<limit,"Belt start timeout"); waitSafe(0.1) end
  stage("Drop"); output("left",gate[i],false); waitSafe(c.drop); output("left",gate[i],true)
  beltDeadline=os.epoch("utc")+cfg.beltRun*1000; phase="Cycle complete"; log("Belt run-on "..cfg.beltRun.."s"); log(phase)
 elseif a=="set" then
  local limits={rpm={-256,256},extend={0.1,30},retract={0.1,30},offset={0,60},formation={0,60},drain={0,60},drop={0.1,30},pulse={0.1,2},beltRPM={-256,256},beltAccel={0,30},beltDecel={0,30},beltRun={0,300},feRun={0,300}}
  local l=limits[m.field]; local v=m.value
  assert(l and type(v)=="number" and v>=l[1] and v<=l[2] and v==v,"Invalid setting")
  if m.field=="beltRPM" and beltTarget~=0 then targetBelt(v,math.abs(v)>math.abs(beltSpeed) and cfg.beltAccel or cfg.beltDecel) end
  if m.field=="pulse" or m.field=="beltRPM" or m.field=="beltAccel" or m.field=="beltDecel" or m.field=="beltRun" or m.field=="feRun" then cfg[m.field]=v elseif m.all then for n=1,8 do cfg.chambers[n][m.field]=v end else c[m.field]=v end
  save()
  local f=assert(fs.open(path,"r")); local saved=textutils.unserialize(f.readAll()); f.close()
  local actual=setting(saved,i,m.field)
  assert(actual==v,"Saved value mismatch")
  if m.all then for n=1,8 do assert(setting(saved,n,m.field)==v,"Mismatch chamber "..n) end end
  log("READBACK "..m.field.."="..actual..(m.all and " ALL" or " C"..i))
  return actual
 elseif a=="lava" or a=="water" then
  assert(colors.test(leftMask,gate[i]),"Close floor first")
  local old=fluid[i][a]; trackedPulse(i,a,old=="in" and "out" or old=="out" and "in" or "unknown")
 elseif a=="extend" or a=="retract" then
  local duration=a=="extend" and c.extend or c.retract
  assert(type(duration)=="number" and duration>=0.1 and duration<=30,"Invalid motion duration")
  log("MOTOR "..i.." "..a.." "..duration.."s")
  local ok,err=pcall(function() motors[i].setSpeed(a=="extend" and c.rpm or -c.rpm); local deadline=os.epoch("utc")+duration*1000; while not emergency and os.epoch("utc")<deadline do sleep(0.05) end end)
  motors[i].stop(); log("MOTOR "..i.." stopped"); if not ok then error(err) end
 elseif a=="gate_on" or a=="gate_off" then output("left",gate[i],a=="gate_on")
 elseif a=="lights_on" or a=="lights_off" then output("left",colors.lightGray,a=="lights_on")
 elseif a=="engine_on" or a=="engine_off" then feAuto=false; feDeadline=nil; output("left",colors.cyan,a=="engine_on")
 elseif a=="belt_on" then if feAuto then feDeadline=nil end; beltDeadline=nil; targetBelt(cfg.beltRPM,cfg.beltAccel)
 elseif a=="belt_off" then beltDeadline=nil; targetBelt(0,cfg.beltDecel)
 else error("Unknown action") end
end
local function halt()
 feDeadline=nil; feAuto=false; beltDeadline=nil; beltRamp=nil; beltTarget=0; beltSpeed=0; closeFloors(); rs.setBundledOutput("right",0); output("left",colors.cyan,false); stop(); beltRunning=false
end
local function recover()
 phase="ESTOP retrieving"; busy=true; emergency=false
 for i=1,8 do for _,k in ipairs({"lava","water"}) do
  if emergency then phase="ESTOP check fluids"; return end
  if fluid[i][k]=="out" then
   local color=k=="lava" and lava[i] or water[i]; fluid[i][k]="unknown"
   log("ESTOP retrieve C"..i.." "..k); output("right",color,true); sleep(cfg.pulse); output("right",color,false)
   if not emergency then fluid[i][k]="in"; sleep(0.5) end
  end
 end end
 phase="ESTOP check fluids"; log("Recovery attempted; inspect buckets")
end
local function park()
 waitSafe(0); assert(homed,"Home drills first"); closeFloors(); rs.setBundledOutput("right",0)
 for i=1,8 do local c=cfg.chambers[i]; assert(type(c.rpm)=="number" and math.abs(c.rpm)>0 and math.abs(c.rpm)<=256 and type(c.extend)=="number" and c.extend>=0.1 and c.extend<=30,"Invalid park settings C"..i) end
 beltDeadline=nil; feDeadline=nil; feAuto=false; targetBelt(0,cfg.beltDecel); phase="Parking: belt stop"; local limit=os.epoch("utc")+1000*(cfg.beltDecel+5); while beltRamp do assert(os.epoch("utc")<limit,"Belt stop timeout"); waitSafe(0.1) end
 output("left",colors.cyan,false)
 staggerDrills(1,"extend","Parking")
 waitSafe(0); output("left",floorMask,false); parked=true; phase="Maintenance position"; log(phase)
end
local function worker()
 local ok,e=pcall(homeDrills); if not ok then latched=true; halt(); phase="Homing interrupted"; notice=tostring(e); log(notice) end; busy=false
 while true do
  if emergency then halt(); recover(); busy=false end
  if maintenanceRequested then maintenanceRequested=false; local ok,e=pcall(park); if ok then return else parked=false; latched=true; halt(); notice=tostring(e); phase="Parking aborted"; busy=false end end
  if job then local j=job; job=nil; local ok,e=pcall(run,j.m); if not ok or emergency then halt(); if j.m.action=="cycle" or not homed then latched=true; phase="ESTOP / check fluids" end end; busy=false; notice=ok and ("Done: "..j.m.action) or tostring(e); log("ACK #"..tostring(j.m.request).." "..notice); rednet.send(j.sender,{kind="ack",ok=ok,notice=notice,request=j.m.request,field=j.m.field,i=j.m.i,all=j.m.all,value=ok and e or nil},protocol) end
  sleep(0.05)
 end
end
local lastRequests={}
local function network()
 while true do
  local sender,m=rednet.receive(protocol)
  if type(m)=="table" then
   if m.kind=="discover" then rednet.send(sender,status(),protocol)
   elseif m.kind=="command" then
    log("RX #"..tostring(m.request).." "..tostring(m.action).." "..tostring(m.field or "").." "..tostring(m.value or "")..(m.all and " ALL" or " C"..tostring(m.i)))
    if m.request~=nil and lastRequests[sender]==m.request and m.action~="stop_all" and m.action~="belt_off" then log("Duplicate ignored")
    elseif m.action=="stop_all" then latched=true; phase="ESTOP / check fluids"; emergency=true; job=nil; maintenanceRequested=false; parked=false; halt(); rednet.send(sender,{kind="ack",ok=true,notice="STOP requested",request=m.request},protocol)
    elseif m.action=="belt_off" and not busy and not latched then beltDeadline=nil; targetBelt(0,cfg.beltDecel); rednet.send(sender,{kind="ack",ok=true,notice="Belt stopping",request=m.request},protocol)
    elseif latched and m.action~="reset_stop" then rednet.send(sender,{kind="ack",ok=false,notice="ESTOP latched",request=m.request},protocol)
    elseif busy then log("REJECT busy"); rednet.send(sender,{kind="ack",ok=false,notice="Busy",request=m.request},protocol)
    else lastRequests[sender]=m.request; busy=true; job={sender=sender,m=m} end
   end
  end
 end
end
local function ui()
 while true do
  term.clear(); term.setCursorPos(1,1); print("STONE-001 | CALIBRATION"); print("Pocket remote / single cycle test"); print(phase.." | "..notice); print("Q twice: park (verify dry) | Ctrl-T: stop"); local w,h=term.getSize(); for n=math.max(1,#logs-h+5),#logs do print(logs[n]:sub(1,w)) end
  local timer=os.startTimer(0.5)
  while true do local e,k=os.pullEventRaw(); if e=="terminate" then return end; if e=="key" and k==keys.q then if busy or latched then notice="Wait until idle; reset ESTOP first" elseif os.epoch("utc")<confirmUntil then busy=true; maintenanceRequested=true; confirmUntil=0 else confirmUntil=os.epoch("utc")+10000; notice="Verify ALL chambers dry. Q again to park" end end; if e=="timer" and k==timer then break end end
 end
end
local ok,e=pcall(parallel.waitForAny,worker,network,ui,beltWorker)
if not ok or not parked or emergency or latched then halt() else print("Parked: floors open, drills extended") end
if not ok then printError(e) end
