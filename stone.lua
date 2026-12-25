local protocol="tgt.craftos.v1"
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
local collectors=0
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
local function oldStatus()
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
  if collectors==0 and beltDeadline and os.epoch("utc")>=beltDeadline then beltDeadline=nil; targetBelt(0,cfg.beltDecel) end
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

local enabled,states,active,ready,cycles,due={},{},{},{},{},{}
local production=false
local stockMode=false
local stockDemand=false
local lowStacks,highStacks=8,16
local lastStart=nil
local cursor=1
local function eligible(i) return enabled[i] and ready[i] and not active[i] end
local function nextChamber() for n=0,7 do local i=(cursor+n-1)%8+1; if eligible(i) then return i end end end
local startOffset=3
local stock={ok=false,full=true,count=0}
local controlPath="stone-production.cfg"
if fs.exists(controlPath) then local f=fs.open(controlPath,"r"); local d=textutils.unserialize(f.readAll()); f.close(); if type(d)=="table" then lowStacks=math.max(0,math.floor(tonumber(d.lowStacks) or 8)); highStacks=math.max(lowStacks+1,math.floor(tonumber(d.highStacks) or 16)); startOffset=tonumber(d.offset) or 3; enabled=type(d.enabled)=="table" and d.enabled or {} end end
startOffset=math.max(0,math.min(30,startOffset))
for i=1,8 do if enabled[i]==nil then enabled[i]=true end; states[i]="Idle"; cycles[i]=0; due[i]=0 end
local function saveControl()
 local f=assert(fs.open(controlPath,"w")); f.write(textutils.serialize({offset=startOffset,enabled=enabled,lowStacks=lowStacks,highStacks=highStacks})); f.close()
end
local function anyActive() for i=1,8 do if active[i] then return true end end return false end
local function halt()
 production=false; homed=false; collectors=0; feDeadline=nil; feAuto=false; beltDeadline=nil; beltRamp=nil; beltTarget=0; beltSpeed=0; beltRunning=false
 closeFloors(); rs.setBundledOutput("right",0); output("left",colors.cyan,false); stop()
end
local function fault(e)
 latched=true; emergency=true; production=false; notice=tostring(e); log(notice)
 closeFloors(); rs.setBundledOutput("right",0); output("left",colors.cyan,false)
end
local function stage(i,name) waitSafe(0); states[i]=name end
local function cycle(i)
 local c=cfg.chambers[i]
 assert(ready[i],"Verify chamber first")
 stage(i,"Lava"); output("left",gate[i],true); waitSafe(0.5); trackedPulse(i,"lava","out"); waitSafe(c.offset)
 stage(i,"Water"); trackedPulse(i,"water","out"); waitSafe(c.formation)
 stage(i,"Retrieve"); trackedPulse(i,"lava","in"); waitSafe(0.5); trackedPulse(i,"water","in"); waitSafe(c.drain)
 stage(i,"Drill down"); motors[i].setSpeed(c.rpm); waitSafe(c.extend); motors[i].stop()
 stage(i,"Drill up"); motors[i].setSpeed(-c.rpm); waitSafe(c.retract); motors[i].stop()
 stage(i,"Collection"); collectors=collectors+1; beltDeadline=nil; feDeadline=nil; feAuto=true; output("left",colors.cyan,true)
 if beltTarget~=cfg.beltRPM then targetBelt(cfg.beltRPM,cfg.beltAccel) end
 local limit=os.epoch("utc")+(cfg.beltAccel+5)*1000
 while beltRamp or beltSpeed~=cfg.beltRPM do assert(os.epoch("utc")<limit,"Belt start timeout"); waitSafe(0.1) end
 stage(i,"Drop"); output("left",gate[i],false); waitSafe(c.drop); output("left",gate[i],true)
 collectors=collectors-1; beltDeadline=os.epoch("utc")+cfg.beltRun*1000; cycles[i]=cycles[i]+1
end
local function chamber(i)
 while true do
  if production and (not stockMode or stockDemand) and enabled[i] and ready[i] and not busy and not latched and stock.ok and not stock.full and (not lastStart or os.epoch("utc")-lastStart>=startOffset*1000) and nextChamber()==i then
   active[i]=true; lastStart=os.epoch("utc"); cursor=i%8+1; log("C"..i.." cycle start"); local ok,e=pcall(cycle,i); active[i]=false
   if not ok then ready[i]=false; states[i]="Interrupted"; fault(e) else states[i]="Idle" end
  end
  sleep(0.1)
 end
end
local function inventory()
 while true do
  local ok,a,b=pcall(function() return peripheral.call("sophisticatedstorage:barrel_1","list"),peripheral.call("sophisticatedstorage:barrel_1","size") end)
  if ok then local used,count=0,0; for _,v in pairs(a) do used=used+1; if v.name=="minecraft:cobblestone" then count=count+v.count end end; stock={ok=true,full=used>=b,count=count} else stock={ok=false,full=true,count=0} end
  if stockMode and stock.ok then
   if stock.count>=highStacks*64 or stock.full then stockDemand=false elseif stock.count<lowStacks*64 then stockDemand=true end
  end
  sleep(1)
 end
end
local function status()
 local c={}; for i=1,8 do c[i]={enabled=enabled[i],phase=states[i],active=not not active[i],cycles=cycles[i],ready=not not ready[i]} end
 return {v=1,kind="status",node="STONE-001",device="stone",version="0.1.4",mode=latched and "ESTOP" or busy and phase or production and ((not stock.ok or stock.full) and "STOCK PAUSE" or stockMode and (stockDemand and "REFILLING" or "STOCK STANDBY") or "AUTO") or anyActive() and "DRAINING" or "IDLE",chambers=c,stockMode=stockMode,lowStacks=lowStacks,highStacks=highStacks,offset=startOffset,lights=colors.test(leftMask,colors.lightGray),belt=beltSpeed,fe=colors.test(leftMask,colors.cyan),stock=stock,notice=notice}
end
local queue={}
local rebootRequested=false
local function ack(sender,m,ok,reason) rednet.send(sender,{v=1,kind="ack",request=m.request,ok=ok,reason=reason},protocol) end
local function network()
 while true do
  local sender,m=rednet.receive(protocol)
  if type(m)=="table" then
   if m.kind=="discover" then rednet.send(sender,status(),protocol)
   elseif m.kind=="command" and m.node=="STONE-001" then
    if m.action=="estop" then fault("Remote ESTOP"); queue={}; ack(sender,m,true)
    elseif m.action=="reboot" then
     if latched or busy or not homed then ack(sender,m,false,"Reset or wait first")
     elseif not anyActive() and not beltDeadline and not feDeadline and (beltTarget~=0 or colors.test(leftMask,colors.cyan)) then ack(sender,m,false,"Turn belt and FE off first")
     else production=false; rebootRequested=true; queue={}; ack(sender,m,true) end
    elseif m.action=="stop" then production=false; stockMode=false; stockDemand=false; ack(sender,m,true)
    elseif rebootRequested then ack(sender,m,false,"Reboot pending")
    elseif #queue<8 then queue[#queue+1]={sender=sender,m=m} else ack(sender,m,false,"Queue full") end
   end
  end
 end
end
local function command(m)
 local a=m.action; local i=m.i
 if a=="lights_on" or a=="lights_off" then output("left",colors.lightGray,a=="lights_on"); return end
 if a=="reset_stop" then assert(not anyActive(),"Wait for stop"); latched=false; emergency=false; homeDrills(); return end
 assert(not latched and homed,"Reset ESTOP first")
 if a=="offset" then assert(type(m.value)=="number" and m.value>=0 and m.value<=30,"Invalid offset"); startOffset=m.value; saveControl(); return end
 if a=="enable" or a=="disable" then assert(type(i)=="number" and i%1==0 and i>=1 and i<=8,"Invalid chamber"); assert(not production or a=="disable" or ready[i],"Stop and verify chamber first"); enabled[i]=a=="enable"; due[i]=os.epoch("utc"); saveControl(); return end
 if a=="stock_low" or a=="stock_high" then
  local v=m.value; assert(type(v)=="number" and v%1==0 and v>=0 and v<=4096,"Invalid stack count"); assert(a=="stock_low" and v<highStacks or a=="stock_high" and v>lowStacks,"Low must be below high"); if a=="stock_low" then lowStacks=v else highStacks=v end; saveControl(); return
 end
 if a=="start" or a=="stock_auto" then
  assert(not anyActive() and not production,"Already active")
  assert(cfg.beltRPM~=0,"Invalid belt RPM"); busy=true; homeDrills(); busy=false
  local n=0
  for j=1,8 do if enabled[j] then n=n+1; ready[j]=true; fluid[j]={lava="in",water="in"}; output("left",gate[j],true); due[j]=os.epoch("utc")+(n-1)*startOffset*1000 end end
  assert(n>0,"Enable a chamber"); lastStart=nil; cursor=1; stockMode=a=="stock_auto"; stockDemand=stock.ok and stock.count<lowStacks*64; production=true; return
 end
 assert(not production and not anyActive(),"Stop production first")
 if a=="belt_on" then beltDeadline=nil; feDeadline=nil; targetBelt(cfg.beltRPM,cfg.beltAccel); return end
 if a=="belt_off" then beltDeadline=nil; targetBelt(0,cfg.beltDecel); return end
 if a=="engine_on" or a=="engine_off" then feAuto=false; feDeadline=nil; output("left",colors.cyan,a=="engine_on"); return end
 assert(type(i)=="number" and i%1==0 and i>=1 and i<=8,"Invalid chamber")
 ready[i]=false
 local c=cfg.chambers[i]
 if a=="extend" or a=="retract" then motors[i].setSpeed(a=="extend" and c.rpm or -c.rpm); waitSafe(c[a]); motors[i].stop()
 elseif a=="lava" or a=="water" then assert(colors.test(leftMask,gate[i]),"Close floor first"); local old=fluid[i][a]; trackedPulse(i,a,old=="in" and "out" or old=="out" and "in" or "unknown")
 elseif a=="gate_on" or a=="gate_off" then output("left",gate[i],a=="gate_on")
 else error("Unknown action") end
end
local function supervisor()
 local ok,e=pcall(homeDrills); busy=false; if not ok then fault(e) end
 while true do
  if emergency then
   halt()
   while anyActive() do sleep(0.05) end
   emergency=false
   for i=1,8 do ready[i]=false; for _,k in ipairs({"lava","water"}) do
    if not emergency and fluid[i][k]=="out" then local col=k=="lava" and lava[i] or water[i]; fluid[i][k]="unknown"; output("right",col,true); sleep(cfg.pulse); output("right",col,false); if not emergency then fluid[i][k]="in" end end
   end end
   notice="ESTOP: inspect fluids before reset"
  end
  if rebootRequested and not emergency and not latched and not anyActive() and not beltRamp and not beltDeadline and not feDeadline and beltSpeed==0 and not colors.test(leftMask,colors.cyan) then
   local dry=true; for i=1,8 do if fluid[i].lava=="out" or fluid[i].water=="out" then dry=false end end
   if dry then return else rebootRequested=false; notice="Retrieve fluids before reboot" end
  end
  if #queue>0 and not emergency then local j=table.remove(queue,1); local ok,e=pcall(command,j.m); ack(j.sender,j.m,ok,ok and nil or tostring(e)); if not ok then busy=false; notice=tostring(e); if j.m.action=="start" or j.m.action=="stock_auto" or j.m.action=="extend" or j.m.action=="retract" or j.m.action=="reset_stop" or j.m.action=="lava" or j.m.action=="water" then fault(e) end end end
  sleep(0.05)
 end
end
local function ui()
 while true do
  term.clear(); term.setCursorPos(1,1); print("STONE-001 | PRODUCTION"); print(status().mode.." | "..notice); for i=1,8 do print(i.." "..states[i].." "..cycles[i]) end; print("X ESTOP | Q exit (idle)")
  local t=os.startTimer(0.5)
  while true do local e,k=os.pullEventRaw(); if e=="terminate" then return end; if e=="key" and k==keys.x then fault("Local ESTOP") end; if e=="key" and k==keys.q and not production and not anyActive() and not busy then return end; if e=="timer" and k==t then break end end
 end
end
local workers={supervisor,network,inventory,beltWorker,ui}
for i=1,8 do local j=i; workers[#workers+1]=function() chamber(j) end end
local ok,e=pcall(parallel.waitForAny,table.unpack(workers)); halt(); if not ok then printError(e) elseif rebootRequested and not latched then sleep(0.2); os.reboot() end
