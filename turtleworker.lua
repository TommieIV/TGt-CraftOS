-- TGt CraftOS turtleworker v0.1.0 -- manual teaching only
local VERSION, PROTO, PATH = "0.1.0", "tgt.bone.v1", ".turtleworker.cfg"
local args = {...}
assert(turtle, "Requires a turtle")
local roles = {"stone","coal","bone","output","corner1","corner2"}
local directions = {"front","top","bottom"}
local movement = {forward=true,back=true,left=true,right=true,up=true,down=true}
local function readConfig()
 for _,p in ipairs({PATH,PATH..".bak"}) do
  if fs.exists(p) then
   local f=fs.open(p,"r")
   if f then
    local data=textutils.unserialize(f.readAll()); f.close()
    if type(data)=="table" and type(data.farm)=="string" and type(data.points)=="table" and type(data.pos)=="table" then
     if p~=PATH then data.trusted=false end
     return data
    end
   end
  end
 end
end
local cfg=readConfig()
local function save()
 local tmp=PATH..".tmp"
 local f=assert(fs.open(tmp,"w")); f.write(textutils.serialize(cfg)); f.close()
 if fs.exists(PATH) then
  if fs.exists(PATH..".bak") then fs.delete(PATH..".bak") end
  fs.move(PATH,PATH..".bak")
 end
 fs.move(tmp,PATH)
end
local function nameInput(prompt,default)
 write(prompt.." ["..default.."]: ")
 local s=read(); if s=="" then s=default end
 assert(#s<=24 and s:match("^[%w_-]+$"),"Use 1-24 letters, numbers, _ or -")
 return s
end
if args[1]=="setup" or not cfg then
 print("TGt turtle setup")
 local farm=nameInput("Farm",cfg and cfg.farm or "bone001")
 local name=nameInput("Worker",cfg and cfg.name or ("T"..os.getComputerID()))
 if not cfg then cfg={farm=farm,name=name,points={},pos={x=0,y=0,z=0,h=0},trusted=false,reserve=100} end
 cfg.farm=farm; cfg.name=name
 write("Fuel reserve ["..(cfg.reserve or 100).."]: ")
 local s=read(); if s~="" then local n=tonumber(s); assert(n and n>=0 and n<=10000 and n==math.floor(n),"Invalid reserve"); cfg.reserve=n end
 save()
end
if args[1]=="reset" then
 print("Clear taught points and home? Type RESET")
 if read()~="RESET" then print("Cancelled"); return end
 cfg.home=nil; cfg.trusted=false; cfg.pending=nil; cfg.points={}; cfg.pos={x=0,y=0,z=0,h=0}; save()
end
if cfg.pending or fs.exists(PATH..".tmp") then cfg.trusted=false; cfg.pending=nil; save() end
local opened=false
for _,n in ipairs(peripheral.getNames()) do
 if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then rednet.open(n); opened=true end
end
assert(opened,"Wireless modem required")
local pos=cfg.pos
local heading={"F","R","B","L"}
local fuelItems={["minecraft:coal"]=true,["minecraft:charcoal"]=true}
local function clonePos() return {x=pos.x,y=pos.y,z=pos.z,h=pos.h} end
-- Manhattan distance is a lower bound only; this is not a route planner.
local function homeDistance() if cfg.trusted and cfg.home then return math.abs(pos.x)+math.abs(pos.y)+math.abs(pos.z) end end
local function refuel()
 local fuel=turtle.getFuelLevel()
 if fuel=="unlimited" then return true,"Unlimited fuel" end
 local selected=turtle.getSelectedSlot()
 local added=0
 for i=1,16 do
  local item=turtle.getItemDetail(i)
  if item and fuelItems[item.name] then
   turtle.select(i)
   local want=math.max(0,math.ceil((math.min(turtle.getFuelLimit(),math.max(cfg.reserve+(homeDistance() or 0)+80,160))-turtle.getFuelLevel())/80))
   if want>0 then local before=turtle.getFuelLevel(); turtle.refuel(math.min(want,item.count)); added=added+turtle.getFuelLevel()-before end
  end
 end
 turtle.select(selected)
 return added>0,added>0 and ("Fuel +"..added) or "No coal needed/available"
end
local function move(action)
 if action~="left" and action~="right" and type(turtle.getFuelLevel())=="number" and turtle.getFuelLevel()<=cfg.reserve+(homeDistance() or 0) then refuel() end
 -- A write-ahead flag makes interrupted motion require physical re-homing.
 cfg.pending=true; save()
 local methods={left="turnLeft",right="turnRight"}
 local ok,err=turtle[methods[action] or action]()
 if ok and cfg.trusted then
  if action=="left" then pos.h=(pos.h+3)%4
  elseif action=="right" then pos.h=(pos.h+1)%4
  elseif action=="up" then pos.y=pos.y+1
  elseif action=="down" then pos.y=pos.y-1
  else
   local d=action=="forward" and 1 or -1
   local dx={0,1,0,-1}; local dz={1,0,-1,0}
   pos.x=pos.x+d*dx[pos.h+1]; pos.z=pos.z+d*dz[pos.h+1]
  end
 end
 cfg.pending=nil; save()
 return ok,ok and action or tostring(err or "Blocked")
end
local function teach(role,side)
 if role=="home" then
  if cfg.home then return false,"Home exists; use REHOME" end
  pos.x,pos.y,pos.z,pos.h=0,0,0,0; cfg.home=true; cfg.trusted=true; save()
  return true,"Home saved"
 end
 if role=="rehome" then
  if not cfg.home then return false,"Teach home first" end
  pos.x,pos.y,pos.z,pos.h=0,0,0,0; cfg.trusted=true; save()
  return true,"At saved home"
 end
 if not cfg.trusted then return false,"Teach/rehome first" end
 local valid=false
 for _,r in ipairs(roles) do if r==role then valid=true end end
 if not valid then return false,"Unknown point" end
 local point=clonePos()
 if role~="corner1" and role~="corner2" then
  local method=({front="inspect",top="inspectUp",bottom="inspectDown"})[side]
  if not method then return false,"Invalid access side" end
  local ok,block=turtle[method]()
  if not ok then return false,"No block on "..side end
  point.side=side; point.block=block.name
 end
 cfg.points[role]=point; save()
 return true,role.." saved"
end
local notice=cfg.trusted and "Ready" or "Teach home / rehome"
local function status()
 local used,coal=0,0
 for i=1,16 do local item=turtle.getItemDetail(i); if item then used=used+1; if fuelItems[item.name] then coal=coal+item.count end end end
 return {v=1,kind="worker",version=VERSION,farm=cfg.farm,name=cfg.name,home=cfg.home==true,trusted=cfg.trusted==true,
  pos=clonePos(),points=cfg.points,fuel=turtle.getFuelLevel(),limit=turtle.getFuelLimit(),reserve=cfg.reserve,
  distance=homeDistance(),coal=coal,used=used,notice=notice}
end
local function broadcast() rednet.broadcast(status(),PROTO) end
local function execute(action,role,side)
 if movement[action] then return move(action)
 elseif action=="teach" then return teach(role,side)
 elseif action=="refuel" then return refuel()
 elseif action=="stop" then return true,"Stopped (manual mode)"
 else return false,"Unknown action" end
end
-- Refuse duplicate requests even if the client repeats the packet.
local recent,order={},{}
local function reply(sender,m)
 if type(m.request)~="string" or #m.request>100 then return end
 local key=tostring(sender)..":"..m.request
 local ack=recent[key]
 if not ack then
  local ok,msg=execute(m.action,m.role,m.side)
  notice=tostring(msg)
  ack={v=1,kind="ack",farm=cfg.farm,request=m.request,ok=ok==true,message=notice}
  recent[key]=ack; order[#order+1]=key
  if #order>64 then recent[table.remove(order,1)]=nil end
 end
 rednet.send(sender,ack,PROTO); rednet.send(sender,status(),PROTO)
end
local roleIndex,sideIndex=1,1
local localConfirm
local teachRoles={"home","rehome","stone","coal","bone","output","corner1","corner2"}
local function draw()
 term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear()
 local w,h=term.getSize()
 local function line(y,s,fg,bg)
  if y>h then return end
  term.setCursorPos(1,y); term.setTextColor(fg or colors.white); term.setBackgroundColor(bg or colors.black)
  term.write((s..string.rep(" ",w)):sub(1,w))
 end
 line(1," TGt | TURTLE "..cfg.name,colors.white,colors.red)
 line(2,cfg.farm.." #"..os.getComputerID())
 line(3,cfg.trusted and ("Pos "..pos.x..","..pos.y..","..pos.z.." "..heading[pos.h+1]) or "POSITION UNKNOWN",cfg.trusted and colors.lime or colors.orange)
 local s=status()
 line(4,"Fuel "..s.fuel.." / "..s.limit,type(s.fuel)=="number" and s.fuel<=s.reserve+(s.distance or 0) and colors.orange or colors.white)
 line(5,"Coal "..s.coal.." Slots "..s.used.."/16")
 line(6,"Home min "..tostring(s.distance or "?").." Reserve "..s.reserve)
 line(7," W/S move  A/D turn  Up/Dn height")
 line(8," F: refuel  X: stop  Q: quit")
 line(9," T: point "..teachRoles[roleIndex],colors.white,colors.blue)
 line(10," B: side "..directions[sideIndex])
 line(11," Enter: save point")
 line(13,notice,colors.yellow)
end
local function localCommand(a,r,s)
 local ok,msg=execute(a,r,s); notice=tostring(msg); broadcast()
end
local keymap={[keys.w]="forward",[keys.s]="back",[keys.a]="left",[keys.d]="right",[keys.up]="up",[keys.down]="down"}
broadcast()
local timer=os.startTimer(2)
while true do
 draw()
 local e,a,b,c=os.pullEvent()
 if e=="timer" and a==timer then broadcast(); timer=os.startTimer(2)
 elseif e=="rednet_message" and c==PROTO and type(b)=="table" and b.v==1 then
  if b.kind=="discover" and (not b.farm or b.farm==cfg.farm) then rednet.send(a,status(),PROTO)
  elseif b.kind=="command" and b.farm==cfg.farm then reply(a,b) end
 elseif e=="key" and not b then
  if a==keys.q then break
  elseif keymap[a] then localConfirm=nil; localCommand(keymap[a])
  elseif a==keys.t then localConfirm=nil; roleIndex=roleIndex%#teachRoles+1
  elseif a==keys.b then sideIndex=sideIndex%#directions+1
  elseif a==keys.enter then
   local role=teachRoles[roleIndex]
   if (role=="home" or role=="rehome") and (not localConfirm or os.epoch("utc")-localConfirm>5000) then
    localConfirm=os.epoch("utc"); notice="At home? Enter again"
   else localConfirm=nil; localCommand("teach",role,directions[sideIndex]) end
  elseif a==keys.f then localCommand("refuel")
  elseif a==keys.x then localCommand("stop") end
 end
end
term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear(); term.setCursorPos(1,1)
