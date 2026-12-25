-- AIR-001 v0.1.9
local protocol="tgt.air.v1"
local names={"back","electric_motor_13","electric_motor_12"}
local cfg={reverse={false,false,false},max={256,128,128},rise={32,32,32},ret={32,32,32},bump={5,5,5},init={26,0,0}}
if fs.exists("air.cfg") then local f=fs.open("air.cfg","r"); local d=textutils.unserialize(f.readAll()); f.close(); if type(d)=="table" then for k,v in pairs(cfg) do if type(d[k])=="table" then cfg[k]=d[k] end end end end
local function save() local f=fs.open("air.cfg","w"); f.write(textutils.serialize(cfg)); f.close() end
local modem=assert(peripheral.find("modem",function(n,m) return m.isWireless() end),"Wireless modem required")
rednet.open(peripheral.getName(modem))
local rpm={0,0,0}; local input={0,0,0}; local actual={0,0,0}; local errors={}; local cruise=false; local trim=false; local neutralAt={0,0,0}; local savedRequest=nil; local last=0; local owner=nil
local function stop() rpm={0,0,0}; input={0,0,0}; cruise=false; trim=false; neutralAt={0,0,0} end
local function clamp(x,a,b) return math.max(a,math.min(b,x)) end
local lastTick=os.epoch('utc')
local function tick()
 local now=os.epoch("utc")
 local dt=math.min(0.25,math.max(0.05,(now-lastTick)/1000)); lastTick=now
 if now-last>1200 then input={0,0,0}; cruise=false; trim=false; neutralAt={0,0,0}; owner=nil; savedRequest=nil end
 for i=1,3 do
  local v=input[i]
  if i~=1 and v~=0 and not trim then
   
   local rate=(i==1 and v<0) and cfg.ret[i] or cfg.rise[i]
   local step=rate==0 and 2*cfg.max[i] or rate*dt
   rpm[i]=clamp(rpm[i]+v*step,i==1 and 0 or -cfg.max[i],cfg.max[i])
  elseif not trim and now>=neutralAt[i] and (i==2 or (i==3 and not cruise)) then local step=cfg.ret[i]==0 and 2*cfg.max[i] or cfg.ret[i]*dt; rpm[i]=rpm[i]>0 and math.max(0,rpm[i]-step) or math.min(0,rpm[i]+step) end
  local target=math.floor(rpm[i]+0.5)*(cfg.reverse[i] and -1 or 1)
  local ok,e=pcall(function() local m=assert(peripheral.wrap(names[i]),"Missing "..names[i]); if m.getSpeed()~=target then if target==0 then m.stop() else m.setSpeed(target) end end; actual[i]=m.getSpeed() end)
  errors[i]=ok and "" or tostring(e)
 end
end
local rebootRequested=false
local function status(id,ack) rednet.send(id,{kind="status",node="AIR-001",rpm=rpm,actual=actual,errors=errors,cfg=cfg,cruise=cruise,ack=ack or savedRequest,trim=trim,magnet=redstone.getOutput("left"),version='0.1.8',release='0.1.9',rebootSupported=true},protocol) end
local function receive(id,m)
 if type(m)~="table" then return end
 if m.kind=="discover" then status(id); return end
 if m.kind=="reboot" then
  local ok,reason=true,"Rebooting aircraft"
  if owner and owner~=id then ok=false;reason="Another pilot has control" end
  for i=1,3 do
   local valid,speed=pcall(function() return assert(peripheral.wrap(names[i])).getSpeed() end)
   if not valid or speed~=0 or rpm[i]~=0 or actual[i]~=0 or input[i]~=0 or errors[i]~="" then ok=false;reason="Land and stop all motors first" end
  end
  if ok then rebootRequested=true end
  rednet.send(id,{kind="reboot_ack",request=m.request,ok=ok,reason=reason},protocol)
  return
 end
 if owner and owner~=id then return end
 owner=id; last=os.epoch("utc")
 if m.kind=="input" and type(m.axes)=="table" then for i=1,3 do input[i]=clamp(tonumber(m.axes[i]) or 0,-1,1) end
 elseif m.kind=="trim" and type(m.value)=="boolean" then if trim~=m.value then trim=m.value; input={0,0,0} end
 elseif m.kind=="bump" then local i=tonumber(m.axis); if i and i%1==0 and i>=1 and i<=3 and (i==1 or trim) then local dir=clamp(tonumber(m.dir) or 0,-1,1); local nextRPM=rpm[i]+dir*cfg.bump[i]; if i==1 and rpm[i]==0 and dir>0 then nextRPM=cfg.init[1]>0 and cfg.init[1] or cfg.bump[1] end; rpm[i]=clamp(nextRPM,i==1 and 0 or -cfg.max[i],cfg.max[i]); neutralAt[i]=os.epoch('utc')+350; end
 elseif m.kind=="magnet" and type(m.value)=="boolean" then redstone.setOutput("left",m.value)
 elseif m.kind=="stop" then stop()
 elseif m.kind=="snappy" then for i=1,3 do cfg.rise[i]=0; cfg.ret[i]=0 end; save()
 elseif m.kind=="cruise" then cruise=not cruise
 elseif m.kind=="config" then local i=tonumber(m.axis); local k=m.field; if i and i>=1 and i<=3 and i%1==0 and (k=="reverse" or k=="max" or k=="rise" or k=="ret" or k=="bump" or (k=="init" and i==1)) then if k=="reverse" then cfg[k][i]=type(m.value)=="boolean" and m.value or (m.value==nil and not cfg[k][i]) else cfg[k][i]=clamp(tonumber(m.value) or cfg[k][i],(k=="max" or k=="bump") and 1 or 0,(k=="max" or k=="bump" or k=="init") and 256 or 2048) end; rpm[i]=clamp(rpm[i],i==1 and 0 or -cfg.max[i],cfg.max[i]); save(); savedRequest=m.request end end
 status(id,m.request)
end
stop()
local function control()
 while true do tick(); sleep(0.05) end
end
local function network()
while true do
 local e,a,b,c=os.pullEvent()
 if e=="rednet_message" and c==protocol then receive(a,b); if rebootRequested then return end
 elseif e=="key" and a==keys.x then stop()
 elseif e=="key" and a==keys.m and not b then redstone.setOutput("left",not redstone.getOutput("left")) end
end

end
local function display()
 while true do term.clear(); term.setCursorPos(1,1); print("AIR-001 v0.1.9"); print("M: Magnet "..(redstone.getOutput("left") and "ON" or "OFF")); for i=1,3 do print(names[i].." "..actual[i].." RPM"); if errors[i]~="" then print(errors[i]) end end; sleep(0.25) end
end
parallel.waitForAny(control,network,display)
if rebootRequested then sleep(0.25); os.reboot() end
