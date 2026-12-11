-- TGt CraftOS | TREE-001 v0.7.1
local names={"electric_motor_0","electric_motor_1","electric_motor_2"}
local cfg={extendRPM=32,extendTime=3,cutTime=5,retractRPM=-32,retractTime=3,plantRPM=32,plantTime=2,boneRPM=64,boneTimeout=30,boneTest=2,bonePause=0.5,sawLocked=0,plantLocked=0,boneLocked=0,cycleDelay=1,cycles=0,boneEnabled=0,resumeAuto=1,autoRequested=0,recycle=1,reserve=64,recycled=0,sapLow=16,boneLow=32,boneFallback=0,boneHopper="minecraft:hopper_0",boneDeployer="create:deployer_0",sapHopper="minecraft:hopper_1",sapDeployer="create:deployer_1",output="sophisticatedstorage:barrel_0"}
local fields={
 {"Extend RPM","extendRPM",-256,256,1},{"Extend seconds","extendTime",0.1,3600,0.5},
 {"Cut seconds","cutTime",0.1,3600,0.5},{"Retract RPM","retractRPM",-256,256,1},
 {"Retract seconds","retractTime",0.1,3600,0.5},{"Planter RPM","plantRPM",-256,256,1},
 {"Plant seconds","plantTime",0.1,3600,0.5},{"Bone meal RPM","boneRPM",-256,256,1},
 {"Growth timeout","boneTimeout",0.1,3600,1},{"Bone test seconds","boneTest",0.1,3600,0.5},
 {"Cycle delay","cycleDelay",0.1,3600,0.5},{"Pulse pause","bonePause",0.1,3600,0.5}}
fields[13]={"Sapling warning","sapLow",1,99999,1}; fields[14]={"Bone warning","boneLow",1,99999,1}
fields[15]={"Sapling reserve","reserve",1,320,1}
local allFields=fields
local locks={"sawLocked","plantLocked","boneLocked"}
local function save()
 local f=assert(fs.open("tree.cfg","w")); f.write(textutils.serialize(cfg)); f.close()
end
local function load()
 if not fs.exists("tree.cfg") then return end
 local f=assert(fs.open("tree.cfg","r")); local d=textutils.unserialize(f.readAll()); f.close()
 if type(d)~="table" then return end
 for _,v in ipairs(allFields) do local n=d[v[2]]; if type(n)=="number" and n>=v[3] and n<=v[4] and n~=0 then cfg[v[2]]=n end end
 for _,k in ipairs(locks) do if d[k]==1 then cfg[k]=1 end end
 for _,k in ipairs({"boneHopper","boneDeployer","sapHopper","sapDeployer","output"}) do if type(d[k])=="string" then cfg[k]=d[k] end end
 if d.recycle==0 then cfg.recycle=0 end
 if type(d.recycled)=="number" and d.recycled>=0 then cfg.recycled=math.floor(d.recycled) end
 if d.boneFallback==1 then cfg.boneFallback=1 end
 if d.resumeAuto==0 then cfg.resumeAuto=0 end
 if d.autoRequested==1 then cfg.autoRequested=1 end
 if d.boneEnabled==1 then cfg.boneEnabled=1 end
 if type(d.cycles)=="number" and d.cycles>=0 then cfg.cycles=math.floor(d.cycles) end
end
local mode,phase,fault="IDLE","Standby",nil
local deadline,active,manualMotor,growthEnd
local stageTimer
local function now() return os.epoch("utc")/1000 end
local function motor(i) return assert(peripheral.wrap(names[i]),"Missing motor "..names[i]) end
local function stopAll()
 local failed={}
 for i,n in ipairs(names) do
  local ok=pcall(function() motor(i).stop() end)
  if not ok then failed[#failed+1]=n end
 end
 return #failed==0,table.concat(failed,", ")
end
local function halt(reason)
 local clear=cfg.autoRequested==1
 cfg.autoRequested=0
 if stageTimer then os.cancelTimer(stageTimer); stageTimer=nil end
 mode="IDLE"; deadline=nil; manualMotor=nil; phase=reason or "Stopped"
 local ok,err=stopAll()
 if not ok then fault="Stop failed: "..err end
 if clear then save() end
end
local function fail(err) fault=tostring(err); halt("FAULT") end
local function sensor() return redstone.getInput("left") end
local function snapshot() local a={} for k,v in pairs(cfg) do a[k]=v end return a end
local commanded={0,0,0}
local function drive(i,rpm) motor(i).setSpeed(rpm); commanded[i]=rpm end
local function stop(i) motor(i).stop(); commanded[i]=0 end
local function stage(p,t)
 if stageTimer then os.cancelTimer(stageTimer) end
 phase=p; deadline=now()+t; stageTimer=os.startTimer(t)
end
local supply={ready=false}
local function readInventory(name,item)
 local list=peripheral.call(name,"list")
 local count,used=0,0
 for _,v in pairs(list) do used=used+1; if not item or v.name==item then count=count+v.count end end
 return count,used
end
local function scan()
 local a={ready=false}
 local ok,err=pcall(function()
 a.sapH=readInventory(cfg.sapHopper,"minecraft:birch_sapling")
 a.sapD=readInventory(cfg.sapDeployer,"minecraft:birch_sapling")
 a.boneH=readInventory(cfg.boneHopper,"minecraft:bone_meal")
 a.boneD=readInventory(cfg.boneDeployer,"minecraft:bone_meal")
 a.items,a.used=0,0; a.contents={}
 for _,v in pairs(peripheral.call(cfg.output,"list")) do
  a.items=a.items+v.count; a.used=a.used+1
  a.contents[v.name]=(a.contents[v.name] or 0)+v.count
 end
 a.slots=peripheral.call(cfg.output,"size")
 a.sap=a.sapH+a.sapD; a.bone=a.boneH+a.boneD
 a.ready=true
 end)
 if not ok then a.error=tostring(err) end
 supply=a
end
local function recycleSaplings()
 if mode~="AUTO" or cfg.recycle~=1 or not supply.ready then return end
 local need=cfg.reserve-supply.sapH
 if need<=0 then return end
 for slot,v in pairs(peripheral.call(cfg.output,"list")) do
  if mode~="AUTO" or cfg.recycle~=1 then return end
  if v.name=="minecraft:birch_sapling" then
   local detail=peripheral.call(cfg.output,"getItemDetail",slot)
   if detail and detail.name=="minecraft:birch_sapling" then
    local moved=peripheral.call(cfg.output,"pushItems",cfg.sapHopper,slot,math.min(need,detail.count))
    if moved>0 then cfg.recycled=cfg.recycled+moved; save(); need=need-moved end
    if need<=0 then break end
   end
  end
 end
end
local function waitFor(p)
 if stageTimer then os.cancelTimer(stageTimer); stageTimer=nil end
 deadline=nil; phase=p
end
local function extend()
 if not supply.ready then waitFor("WAIT INVENTORY")
 elseif supply.used>=supply.slots then waitFor("WAIT OUTPUT SPACE")
 else drive(1,active.extendRPM); stage("EXTENDING",active.extendTime) end
end
local function grow()
 if sensor() then extend()
 elseif active.boneEnabled==0 then
  if stageTimer then os.cancelTimer(stageTimer); stageTimer=nil end
  deadline=nil; phase="WAITING FOR TREE"
 elseif not supply.ready then waitFor("WAIT GROW INVENTORY")
 elseif supply.bone==0 then waitFor(active.boneFallback==1 and "WAITING FOR TREE" or "WAIT BONE MEAL")
 else growthEnd=now()+active.boneTimeout; drive(3,active.boneRPM); stage("GROWING",active.boneTest) end
end
local function beginCycle()
 active=snapshot()
 if sensor() then extend() elseif not supply.ready then waitFor("WAIT INVENTORY") elseif supply.sap==0 then waitFor("WAIT SAPLINGS") else drive(2,active.plantRPM); stage("PLANTING",active.plantTime) end
end
local function startAuto()
 if mode~="IDLE" then return end
 if cfg.sawLocked~=1 or cfg.plantLocked~=1 or (cfg.boneEnabled==1 and cfg.boneLocked~=1) then fail("Lock required calibrations first"); return end
 if cfg.extendRPM*cfg.retractRPM>=0 then fail("Saw RPM signs must oppose"); return end
 fault=nil; local ok,err=stopAll(); if not ok then fail(err); return end
 cfg.autoRequested=1; save()
 active=snapshot(); mode="AUTO"; drive(1,active.retractRPM); stage("HOMING",active.retractTime)
end
local function manual(i,rpm,t,p)
 if mode~="IDLE" then return end
 fault=nil; local ok,err=stopAll(); if not ok then fail(err); return end
 mode="MANUAL"; manualMotor=i; drive(i,rpm); stage(p,t)
end
local function tick()
 if mode=="IDLE" then return end
 for _,n in ipairs(names) do assert(peripheral.isPresent(n),"Disconnected: "..n) end
 if mode=="MANUAL" and manualMotor==3 and sensor() then halt("Tree detected - bone stopped"); return end
 if mode=="AUTO" and (phase=="WAIT INVENTORY" or phase=="WAIT OUTPUT SPACE" or phase=="WAIT SAPLINGS") then beginCycle(); return end
 if mode=="AUTO" and (phase=="WAIT BONE MEAL" or phase=="WAIT GROW INVENTORY") then grow(); return end
 if phase=="WAITING FOR TREE" then
  if sensor() then extend() end
  return
 end
 if phase=="GROWING" or phase=="BONE PAUSE" then
  if sensor() then stop(3); if mode=="AUTO" then extend() else halt("Growth test complete") end; return end
  if mode=="AUTO" and (not supply.ready or supply.bone==0) then stop(3); grow(); return end
  if now()>=growthEnd then fail("Tree growth timeout"); return end
  if now()>=deadline then
   if phase=="GROWING" then stop(3); stage("BONE PAUSE",active.bonePause)
   else drive(3,active.boneRPM); stage("GROWING",active.boneTest) end
  end
  return
 end
 if mode=="MANUAL" and phase=="SAW TEST CUT" and now()>=deadline then stop(1); stage("TEST REVERSE PAUSE",0.25); return end
 if mode=="MANUAL" and phase=="TEST REVERSE PAUSE" and now()>=deadline then drive(1,active.retractRPM); stage("SAW TEST RETRACT",active.retractTime); return end
 if not deadline or now()<deadline then return end
 if mode=="MANUAL" then stop(manualMotor); halt("Manual complete"); return end
 if phase=="HOMING" then stop(1); beginCycle()
 elseif phase=="DELAY" then beginCycle()
 elseif phase=="PLANTING" then stop(2); grow()
 elseif phase=="GROWING" then fail("Tree growth timeout")
 elseif phase=="EXTENDING" then stage("CUTTING",active.cutTime)
 elseif phase=="CUTTING" then stop(1); stage("REVERSE PAUSE",0.25)
 elseif phase=="REVERSE PAUSE" then drive(1,active.retractRPM); stage("RETRACTING",active.retractTime)
 elseif phase=="RETRACTING" then stop(1); stage("VERIFYING",0.5)
 elseif phase=="VERIFYING" then
  if sensor() then fail("Tree still detected") else cfg.cycles=cfg.cycles+1; save(); stage("DELAY",active.cycleDelay) end
 end
end
local tab,selected,offset=1,1,0
local tabs={"Overview","Saw","Plant","Bone","Supply","Stock"}
local groups={{},{allFields[1],allFields[2],allFields[3],allFields[4],allFields[5]},{allFields[6],allFields[7]},{allFields[8],allFields[10],allFields[12],allFields[9]}}
groups[5]={allFields[13],allFields[14],allFields[15]}; groups[6]={}
groups[4][2][1]="Pulse seconds"
fields=groups[1]
local exiting=false
local hit={}
local resetPending=false
local editing=nil
local replaceInput=false
local editError=nil
local function actions()
 if tab==2 then return {"Reverse saw direction","Test extension","Test full cut cycle","Test retraction"}
 elseif tab==3 then return {"Test planter"}
 else return {"Test single pulse","Test repeated pulses"} end
end
local function rows()
 if tab==1 then return {"START AUTO","STOP ALL","Growth: "..(cfg.boneEnabled==1 and "Bone meal" or "Natural"),resetPending and "CONFIRM RESET" or "Reset counter","Exit controller","Resume on boot: "..(cfg.resumeAuto==1 and "ON" or "OFF")} end
 if tab==6 then local a={"Total items: "..(supply.items or "?"),"Recycled: "..cfg.recycled}; local ids={} for id in pairs(supply.contents or {}) do ids[#ids+1]=id end; table.sort(ids); for _,id in ipairs(ids) do a[#a+1]=supply.contents[id].." "..id:gsub("^minecraft:","") end; a[#a+1]="STOP ALL"; return a end
 if tab==5 then return {"Sapling warning: "..cfg.sapLow,"Bone warning: "..cfg.boneLow,"Sapling reserve: "..cfg.reserve,"Recycle: "..(cfg.recycle==1 and "ON" or "OFF"),"Empty bone: "..(cfg.boneFallback==1 and "Natural" or "Wait"),"Saplings H/D: "..(supply.sapH or "?").."/"..(supply.sapD or "?"),"Bone meal H/D: "..(supply.boneH or "?").."/"..(supply.boneD or "?"),"Output slots: "..(supply.used or "?").."/"..(supply.slots or "?"),"STOP ALL"} end
 local a={}
 for i,f in ipairs(fields) do a[i]=f[1]..": "..cfg[f[2]] end
 for _,v in ipairs(actions()) do a[#a+1]=v end
 a[#a+1]=cfg[locks[tab-1]]==1 and "Unlock calibration" or "Lock calibration"
 a[#a+1]="STOP ALL"
 return a
end
local function switch(t) editing=nil; editError=nil; tab=t; fields=groups[t]; selected=1; offset=0; resetPending=false end
local function change(f,n)
 if mode~="IDLE" or cfg[locks[tab-1]]==1 then return end
 cfg[f[2]]=n; save()
end
local function adjust(dir)
 local f=fields[selected]; if not f then return end
 local n=math.max(f[3],math.min(f[4],cfg[f[2]]+dir*f[5]))
 if n==0 then n=dir end
 change(f,math.floor(n*10+0.5)/10)
end
local function activate()
 if tab==1 then
  if selected==1 then startAuto()
  elseif selected==2 then halt()
  elseif selected==3 and mode=="IDLE" then
   cfg.boneEnabled=1-cfg.boneEnabled; save(); fault=nil
  elseif selected==4 and mode=="IDLE" then
   if resetPending then cfg.cycles=0; save(); resetPending=false else resetPending=true end
  elseif selected==5 then halt(); exiting=true
  elseif selected==6 and mode=="IDLE" then cfg.resumeAuto=1-cfg.resumeAuto; save() end
  return
 end
 if tab==5 and selected==4 and mode=="IDLE" then cfg.recycle=1-cfg.recycle; save(); return end
 if tab==5 and selected==5 and mode=="IDLE" then cfg.boneFallback=1-cfg.boneFallback; save(); return end
 local a=rows(); local action=a[selected]
 if tab==6 then if action=="STOP ALL" then halt() end; return end
 if action=="STOP ALL" then halt(); return end
 if mode~="IDLE" then return end
 if fields[selected] then
  if cfg[locks[tab-1]]~=1 then editing=tostring(cfg[fields[selected][2]]); replaceInput=true; editError=nil else fault="Unlock calibration to edit" end
 elseif action=="Lock calibration" or action=="Unlock calibration" then
  if action=="Lock calibration" and tab==2 and cfg.extendRPM*cfg.retractRPM>=0 then fail("Saw RPM signs must oppose"); return end
  cfg[locks[tab-1]]=1-cfg[locks[tab-1]]; fault=nil; save()
 elseif action=="Reverse saw direction" then
  if cfg.sawLocked==0 then cfg.extendRPM=-cfg.extendRPM; cfg.retractRPM=-cfg.retractRPM; save() end
 elseif action=="Test extension" then manual(1,cfg.extendRPM,cfg.extendTime,"Manual extend")
 elseif action=="Test retraction" then manual(1,cfg.retractRPM,cfg.retractTime,"Manual retract")
 elseif action=="Test full cut cycle" then
  if cfg.extendRPM*cfg.retractRPM>=0 then fail("Saw RPM signs must oppose"); return end
  active=snapshot(); manual(1,active.extendRPM,active.extendTime+active.cutTime,"SAW TEST CUT")
 elseif action=="Test planter" then manual(2,cfg.plantRPM,cfg.plantTime,"Manual planter")
 elseif action=="Test single pulse" then
  if sensor() then halt("Tree already detected"); return end
  manual(3,cfg.boneRPM,cfg.boneTest,"Manual bone meal")
 elseif action=="Test repeated pulses" then
  if sensor() then halt("Tree already detected"); return end
  active=snapshot(); manual(3,active.boneRPM,active.boneTest,"GROWING"); growthEnd=now()+active.boneTimeout
 end
end
local speeds={"?","?","?"}
local function draw()
 local w,h=term.getSize()
 term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear(); hit={}
 local function line(y,s,fg,bg)
  if y<1 or y>h then return end
  term.setCursorPos(1,y); term.setTextColor(fg or colors.white); term.setBackgroundColor(bg or colors.black)
  term.write(string.sub(s..string.rep(" ",w),1,w))
 end
 line(1,"TGt CraftOS | TREE-001 v0.7.1",colors.red)
 local x=1
 for i,t in ipairs(tabs) do
  local s=" "..t.." "; local len=#s
  if x+len-1<=w then
   term.setCursorPos(x,2); term.setBackgroundColor(i==tab and colors.blue or colors.gray); term.setTextColor(colors.white); term.write(s)
   hit[#hit+1]={x,x+len-1,2,"tab",i}
  end
  x=x+len+1
 end
 line(3,mode.." | "..phase, fault and colors.red or colors.lime)
 line(4,"Tree:"..(sensor() and "YES" or "NO").." | Cycles:"..cfg.cycles.." | "..(cfg.boneEnabled==1 and "Bone" or "Natural"))

 if tab==5 then line(5,"Saplings:"..(supply.sap or "?").." Bone:"..(supply.bone or "?"),supply.ready and (supply.sap<cfg.sapLow or (cfg.boneEnabled==1 and supply.bone<cfg.boneLow)) and colors.yellow or colors.white) else line(5,"Saw:"..speeds[1].." Plant:"..speeds[2].." Bone:"..speeds[3]) end
 if supply.recycleError then line(7,"Recycle error: "..supply.recycleError,colors.yellow) elseif not supply.ready then line(7,"Inventory unavailable",colors.yellow) elseif supply.sap<cfg.sapLow or (cfg.boneEnabled==1 and supply.bone<cfg.boneLow) then line(7,"LOW SUPPLIES",colors.yellow) end
 if tab==2 and mode~="IDLE" then line(7,"Saw target RPM: "..commanded[1]) end
 line(6,fault and ("FAULT: "..fault) or (deadline and string.format("Remaining: %.1fs",math.max(0,deadline-now())) or ("Locks: "..(cfg.sawLocked==1 and "S " or "- ")..(cfg.plantLocked==1 and "P " or "- ")..(cfg.boneLocked==1 and "B" or "-"))),fault and colors.red or colors.lightGray)
 local a=rows(); local count=math.max(1,h-(editing and 10 or 9))
 if selected<=offset then offset=selected-1 end
 if selected>offset+count then offset=selected-count end
 offset=math.max(0,math.min(offset,math.max(0,#a-count)))
 for j=1,count do
  local i=offset+j
  if a[i] then
   local y=7+j; local label=(i==selected and "> " or "  ")..a[i]
   if tab>1 and fields[i] then
    local suffix=" [-] [+]"
    label=string.sub(label,1,math.max(0,w-#suffix)); label=label..string.rep(" ",math.max(0,w-#suffix-#label))..suffix
    hit[#hit+1]={w-6,w-4,y,"minus",i}; hit[#hit+1]={w-2,w,y,"plus",i}
   end
   line(y,label,a[i]=="STOP ALL" and colors.red or colors.white,i==selected and colors.blue or colors.gray)
   hit[#hit+1]={1,w,y,"row",i}
  end
 end
 if editing then
  line(h-2,fields[selected][1]..": "..editing.."_",colors.white,colors.blue)
  line(h-1,editError or "Enter save | C cancel | Backspace",editError and colors.red or colors.lightGray)
  line(h,"[Save] [Cancel] [STOP]",colors.yellow)
 else
 line(h-1,tab>1 and "Enter type | Left/Right adjust" or "Arrows select | Enter activate",colors.lightGray)
 end
 if not editing then line(h,"Tab: page | X: STOP | H: home",colors.yellow) end
end
local digitKeys={}
local digitNames={"zero","one","two","three","four","five","six","seven","eight","nine"}
for i,n in ipairs(digitNames) do
 if keys[n] then digitKeys[keys[n]]=tostring(i-1) end
 if keys["numPad"..(i-1)] then digitKeys[keys["numPad"..(i-1)]]=tostring(i-1) end
end
for n,v in pairs({minus="-",period=".",numPadSubtract="-",numPadDecimal="."}) do if keys[n] then digitKeys[keys[n]]=v end end
local function event(e,a,b,c)
 if e=="key" and a==keys.x then editing=nil; halt(); return end
 if editing then
  if e=="mouse_click" and a==1 then
   local _,h=term.getSize()
   if c==h then
    if b<=6 then e="key"; a=keys.enter
    elseif b<=15 then editing=nil; return
    elseif b<=22 then editing=nil; halt(); return end
   elseif c==2 then
    for _,v in ipairs(hit) do if v[4]=="tab" and b>=v[1] and b<=v[2] then switch(v[5]); return end end
   end
  end
  if e=="key" and digitKeys[a] then
   if replaceInput then editing=""; replaceInput=false end
   if #editing<16 then editing=editing..digitKeys[a] end; editError=nil
  elseif e=="paste" and a:match("^[0-9%.%-]+$") and #a<=16 then editing=a; replaceInput=false; editError=nil
  elseif e=="key" then
   if a==keys.escape or a==keys.c then editing=nil
   elseif a==keys.tab then switch(tab%6+1)
   elseif a==keys.backspace then replaceInput=false; editing=editing:sub(1,-2); editError=nil
   elseif a==keys.delete then editing=""; replaceInput=false; editError=nil
   elseif a==keys.enter or a==keys.numPadEnter then
    local f=fields[selected]; local n=tonumber(editing)
    if n and n>=f[3] and n<=f[4] and n~=0 and (not f[2]:find("RPM") or n==math.floor(n)) then change(f,n); editing=nil
    else editError="Invalid value (nonzero, in range)" end
   end
  end
  return
 end
 if e=="key" then
  if a==keys.tab then switch(tab%6+1)
  elseif a==keys.escape or a==keys.h then switch(1)
  elseif a==keys.up then selected=(selected-2)%#rows()+1; resetPending=false
  elseif a==keys.down then selected=selected%#rows()+1; resetPending=false
  elseif a==keys.left then if tab>1 then adjust(-1) else switch((tab-2)%6+1) end
  elseif a==keys.right then if tab>1 then adjust(1) else switch(tab%6+1) end
  elseif a==keys.enter then activate() end
 elseif e=="mouse_click" and a==1 then
  for _,v in ipairs(hit) do
   if c==v[3] and b>=v[1] and b<=v[2] then
    if v[4]=="tab" then switch(v[5])
    else
     if selected~=v[5] then resetPending=false end
     selected=v[5]
     if v[4]=="minus" then adjust(-1) elseif v[4]=="plus" then adjust(1)
     else activate() end
    end
    break
   end
  end
 elseif e=="mouse_scroll" then selected=math.max(1,math.min(#rows(),selected+a)); resetPending=false
 end
end
local protocol="tgt.craftos.v1"
local node="TREE-001"
local function wireless()
 for _,n in ipairs(peripheral.getNames()) do
  if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then rednet.open(n); return true end
 end
 return false
end
local function status()
 return {v=1,kind="status",node=node,device="tree",version="0.7.1",mode=mode,phase=phase,fault=fault,tree=sensor(),cycles=cfg.cycles,growth=cfg.boneEnabled==1 and "bone" or "natural",remaining=deadline and math.max(0,deadline-now()),rpm=speeds,supplies=supply,calibration=snapshot(),actions={"start","stop","extend","retract","cut","plant","bone","bone_repeat","growth_toggle"}}
end
local rebootRequested=false
local function remote(sender,m)
 if type(m)~="table" or m.v~=1 then return end
 if m.kind=="discover" or (m.kind=="status" and m.node==node) then rednet.send(sender,status(),protocol); return end
 if m.kind~="command" or m.node~=node then return end
 local cmd=m.action
 local ok,reason=true,nil
 if cmd=="reboot" then
  if mode~="IDLE" then ok=false; reason="Stop tree first" else rebootRequested=true; exiting=true end
 elseif cmd=="stop" then halt("Remote stop")
 elseif mode~="IDLE" then ok=false; reason="Busy: stop first"
 elseif cmd=="start" then startAuto(); if mode~="AUTO" then ok=false; reason=fault end
 elseif cmd=="growth_toggle" then cfg.boneEnabled=1-cfg.boneEnabled; save()
 elseif cmd=="extend" then manual(1,cfg.extendRPM,cfg.extendTime,"Manual extend")
 elseif cmd=="retract" then manual(1,cfg.retractRPM,cfg.retractTime,"Manual retract")
 elseif cmd=="cut" then
  if cfg.extendRPM*cfg.retractRPM>=0 then ok=false; reason="Saw RPM signs must oppose"
  else active=snapshot(); manual(1,active.extendRPM,active.extendTime+active.cutTime,"SAW TEST CUT") end
 elseif cmd=="plant" then manual(2,cfg.plantRPM,cfg.plantTime,"Manual planter")
 elseif cmd=="bone" or cmd=="bone_repeat" then
  if sensor() then ok=false; reason="Tree already detected"
  elseif cmd=="bone" then manual(3,cfg.boneRPM,cfg.boneTest,"Manual bone meal")
  else active=snapshot(); growthEnd=now()+active.boneTimeout; manual(3,active.boneRPM,active.boneTest,"GROWING") end
 else ok=false; reason="Unknown action" end
 rednet.send(sender,{v=1,kind="ack",node=node,request=m.request,ok=ok,reason=reason},protocol)
 rednet.send(sender,status(),protocol)
end
local function main()
 halt("Standby"); load(); local online=wireless()
 if cfg.resumeAuto==1 and cfg.autoRequested==1 then
  phase="Recovering"; draw(); sleep(3); startAuto()
 elseif cfg.autoRequested==1 then cfg.autoRequested=0; save() end
 draw()
 local function controller()
  local timer=os.startTimer(0.1)
  while not exiting do
   local e,a,b,c=os.pullEventRaw()
   if e=="terminate" then halt("Terminated"); return end
   if e=="timer" and a==timer then timer=os.startTimer(0.1) end
   if e=="timer" and a==stageTimer then stageTimer=nil; deadline=now() end
   local ok,err=pcall(function()
    if e=="key" and a==keys.x then event(e,a,b,c)
    elseif online and e=="rednet_message" and c==protocol then remote(a,b)
    elseif e~="timer" and e~="redstone" then event(e,a,b,c) end
    tick()
   end)
   if not ok then fail(err) end
   draw()
  end
 end
 local function telemetry()
  while true do
   for i=1,3 do local ok,v=pcall(function() return motor(i).getSpeed() end); speeds[i]=ok and tostring(v) or "ERR" end
   sleep(0.2)
  end
 end
 local function inventoryTelemetry() while true do scan(); local ok,err=pcall(recycleSaplings); if not ok then supply.recycleError=tostring(err) end; sleep(0.5) end end
 parallel.waitForAny(controller,telemetry,inventoryTelemetry)
end
local ok,err=pcall(main)
local stopped,why=stopAll()
term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear(); term.setCursorPos(1,1)
print("TREE-001 stopped")
if not ok then cfg.autoRequested=0; pcall(save); print(tostring(err)) end
if not stopped then print("STOP FAILED: "..why) end

if ok and stopped and rebootRequested then sleep(0.2); os.reboot() end
