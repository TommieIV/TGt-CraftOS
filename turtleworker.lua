-- TGt CraftOS turtleworker v0.4.1 -- route teaching and moss cycle
local VERSION, RELEASE, PROTO, PATH = "0.4.0", "0.4.1", "tgt.bone.v1", ".turtleworker.cfg"
local args = {...}
assert(turtle, "Requires a turtle")
local roles = {"stone","coal","bone","output","corner1","corner2","source_top","neutral"}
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
 assert(not cfg.lease or cfg.farm==farm,"Return home and release traffic lock before changing farm")
 cfg.farm=farm; cfg.name=name
 write("Role main/helper ["..(cfg.workerRole or "unset").."]: ")
 local workerRole=read():lower()
 if workerRole~="" then assert(workerRole=="main" or workerRole=="helper","Use main or helper"); cfg.workerRole=workerRole end
 write("Fuel reserve ["..(cfg.reserve or 100).."]: ")
 local s=read(); if s~="" then local n=tonumber(s); assert(n and n>=0 and n<=10000 and n==math.floor(n),"Invalid reserve"); cfg.reserve=n end
 save()
end
if args[1]=="repair" then
 assert(cfg.sourceWork,"No unfinished source work")
 assert(not cfg.pending and not fs.exists(PATH..".tmp") and cfg.trusted and cfg.home and cfg.pos.x==0 and cfg.pos.y==0 and cfg.pos.z==0 and cfg.pos.h==0,"Rehome physically first")
 print("Verify permanent moss and lower block are restored. Type REPAIRED.")
 if read()~="REPAIRED" then return end
 cfg.sourceWork=nil; save()
end
if args[1]=="reset" then
 assert(not cfg.sourceWork,"Repair the source before resetting")
 assert(not cfg.lease,"Return home and release traffic lock before reset")
 print("Clear taught points and home? Type RESET")
 if read()~="RESET" then print("Cancelled"); return end
 cfg.home=nil; cfg.trusted=false; cfg.pending=nil; cfg.points={}; cfg.routes={}; cfg.pos={x=0,y=0,z=0,h=0}; save()
end
if cfg.pending or fs.exists(PATH..".tmp") then cfg.trusted=false; cfg.pending=nil; save() end
local opened=false
for _,n in ipairs(peripheral.getNames()) do
 if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then rednet.open(n); opened=true end
end
assert(opened,"Wireless modem required")
cfg.routes=cfg.routes or {}
local pos=cfg.pos
local recording,job,waiting
local critical=false
local rebootRequested=false
local controller,controllerSeen,controllerLock,controllerAuto
local lastResult=""
local phase="Idle"
local function now() return os.epoch("utc") end
local function same(a,b) return a and b and a.x==b.x and a.y==b.y and a.z==b.z and a.h==b.h end
local function atHome() return cfg.trusted and cfg.home and same(pos,{x=0,y=0,z=0,h=0}) end
local heading={"F","R","B","L"}
local fuelItems={["minecraft:coal"]=true,["minecraft:charcoal"]=true}
local function clonePos() return {x=pos.x,y=pos.y,z=pos.z,h=pos.h} end
-- Manhattan distance is a lower bound only; this is not a route planner.
local function homeDistance() if cfg.trusted and cfg.home then return math.abs(pos.x)+math.abs(pos.y)+math.abs(pos.z) end end
local function refuel(target)
 local fuel=turtle.getFuelLevel()
 if fuel=="unlimited" then return true,"Unlimited fuel" end
 local selected=turtle.getSelectedSlot()
 local added=0
 for i=1,16 do
  local item=turtle.getItemDetail(i)
  if item and fuelItems[item.name] then
   turtle.select(i)
   local want=math.max(0,math.ceil((math.min(turtle.getFuelLimit(),(target or math.max(cfg.reserve+(homeDistance() or 0)+80,160)))-turtle.getFuelLevel())/80))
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
 if ok and recording then
  if #recording.steps>=1024 then recording=nil else recording.steps[#recording.steps+1]=action end
 end
 cfg.pending=nil; save()
 return ok,ok and action or tostring(err or "Blocked")
end
local function teach(role,side)
 if role=="home" then
  cfg.parkedPlot=nil; recording=nil
  if cfg.home then return false,"Home exists; use REHOME" end
  pos.x,pos.y,pos.z,pos.h=0,0,0,0; cfg.home=true; cfg.trusted=true; save()
  return true,"Home saved"
 end
 if role=="rehome" then
  cfg.parkedPlot=nil; recording=nil
  if not cfg.home then return false,"Teach home first" end
  pos.x,pos.y,pos.z,pos.h=0,0,0,0; cfg.trusted=true; save()
  return true,"At saved home"
 end
 if not cfg.trusted then return false,"Teach/rehome first" end
 local valid=false
 for _,r in ipairs(roles) do if r==role then valid=true end end
 if not valid then return false,"Unknown point" end
 local point=clonePos()
 if role~="corner1" and role~="corner2" and role~="source_top" and role~="neutral" then
  local method=({front="inspect",top="inspectUp",bottom="inspectDown"})[side]
  if not method then return false,"Invalid access side" end
  local ok,block=turtle[method]()
  if not ok then return false,"No block on "..side end
  point.side=side; point.block=block.name
 end
 if not same(cfg.points[role],point) then cfg.routes[role]=nil end
 cfg.points[role]=point; save()
 return true,role.." saved"
end
-- Every route is relative to the saved home and has a verified endpoint.
local inverse={forward="back",back="forward",left="right",right="left",up="down",down="up"}
local function reverse(steps)
 local r={}; for i=#steps,1,-1 do r[#r+1]=inverse[steps[i]] end; return r
end
local function cost(steps)
 local n=0; for _,a in ipairs(steps) do if a~="left" and a~="right" then n=n+1 end end; return n
end
local function direct(from,to)
 local p={x=from.x,y=from.y,z=from.z,h=from.h}; local steps={}
 local function add(a) steps[#steps+1]=a end
 local function face(h)
  while p.h~=h do
   if (h-p.h)%4==3 then add("left"); p.h=(p.h+3)%4 else add("right"); p.h=(p.h+1)%4 end
  end
 end
 while p.y<to.y do add("up"); p.y=p.y+1 end
 if p.x~=to.x then face(p.x<to.x and 1 or 3); for i=1,math.abs(p.x-to.x) do add("forward") end end
 if p.z~=to.z then face(p.z<to.z and 0 or 2); for i=1,math.abs(p.z-to.z) do add("forward") end end
 while p.y>to.y do add("down"); p.y=p.y-1 end
 face(to.h)
 return steps
end
local home={x=0,y=0,z=0,h=0}
-- The flight layer is above home and chest standing points, and at
-- least as high as the already-taught plot/source travel layer.
local chestRoles={"output","stone","coal","bone"}
local function flightHeight()
 local y=3
 for _,r in ipairs(chestRoles) do if cfg.points[r] then y=math.max(y,cfg.points[r].y+3) end end
 for _,r in ipairs({"corner1","corner2","source_top"}) do if cfg.points[r] then y=math.max(y,cfg.points[r].y+1) end end
 if cfg.points.neutral then y=math.max(y,cfg.points.neutral.y) end
 return y
end
local function airSteps(from,to)
 if from.x==to.x and from.z==to.z then return direct(from,to) end
 local y=math.max(flightHeight(),from.y,to.y)
 local above={x=to.x,y=y,z=to.z,h=to.h}
 local steps=direct(from,above)
 for _,v in ipairs(direct(above,to)) do steps[#steps+1]=v end
 return steps
end
local function chestPoint(role)
 for _,r in ipairs(chestRoles) do if r==role then return cfg.points[r] end end
end
local function sameAisle(fromRole,toRole)
 local a,b=chestPoint(fromRole),chestPoint(toRole)
 if not a or not b or a.y~=b.y or a.h~=b.h or a.side~="front" or b.side~="front" then return false end
 if a.h%2==0 then return a.z==b.z end
 return a.x==b.x
end
local function route(role)
 local point=cfg.points[role]
 if not point then return nil end
 return airSteps(home,point)
end
local function routeSummary()
 local r={}
 for _,role in ipairs(roles) do
  local steps=route(role)
  if steps then r[role]={custom=false,cost=cost(steps)} end
 end
 return r
end
local function copyChests(points)
 if cfg.workerRole~="helper" or not atHome() or cfg.lease or cfg.sourceWork or controllerAuto then return false,"Helper must be idle at home" end
 if type(points)~="table" then return false,"Invalid chest map" end
 local validated={}
 for _,r in ipairs(chestRoles) do
  local q=points[r]
  if type(q)~="table" or type(q.block)~="string" or (q.side~="front" and q.side~="top" and q.side~="bottom") then return false,"Invalid "..r.." point" end
  for _,k in ipairs({"x","y","z","h"}) do if type(q[k])~="number" or q[k]~=math.floor(q[k]) or math.abs(q[k])>10000 then return false,"Invalid coordinates" end end
  if q.h<0 or q.h>3 then return false,"Invalid heading" end
  validated[r]={x=q.x,y=q.y,z=q.z,h=q.h,side=q.side,block=q.block}
 end
 for r,q in pairs(validated) do cfg.points[r]=q; cfg.routes[r]=nil end
 save(); return true,"Copied MAIN chests"
end
local function plotSafe()
 local a,b=cfg.points.corner1,cfg.points.corner2
 return cfg.parkedPlot==true and cfg.trusted and not cfg.sourceWork and a and b and
  pos.x>=math.min(a.x,b.x) and pos.x<=math.max(a.x,b.x) and pos.z>=math.min(a.z,b.z) and pos.z<=math.max(a.z,b.z) and pos.y<=a.y and pos.y>=a.y-2
end
local function tryRelease()
 if cfg.lease and not cfg.sourceWork and ((cfg.lease.release and (atHome() or plotSafe())) or (atHome() and not job and not waiting)) then
  rednet.send(cfg.lease.controller,{v=1,kind="release",farm=cfg.farm,token=cfg.lease.token},PROTO)
 end
end
local function sourceBlock()
 local p=cfg.points.source_top
 if cfg.workerRole=="main" and p then return {x=p.x,y=p.y-3,z=p.z} end
end
local function inside(a,b,c)
 return c.x>=math.min(a.x,b.x) and c.x<=math.max(a.x,b.x) and c.z>=math.min(a.z,b.z) and c.z<=math.max(a.z,b.z)
end
local function requestJob(action,role)
 if cfg.sourceWork then return false,"Repair source and clear locally" end
 if action=="return" then
  if not cfg.trusted then return false,"Position unknown; rehome" end
  if atHome() then return true,"Already home" end
 else if not atHome() then return false,"Return to home facing first" end end
 if recording then return false,"Save/cancel recording first" end
 if not controller or now()-(controllerSeen or 0)>6500 then return false,"Farm controller offline" end
 if cfg.lease then
  if action=="return" and cfg.lease.controller==controller and controllerLock and controllerLock.owner==os.getComputerID() and controllerLock.token==cfg.lease.token then
   job={action=action,role=role,airRequired=true}; phase="Starting"; return true,"Returning home"
  end
  tryRelease(); return false,"Waiting for previous unlock"
 end
 if action=="test" and not route(role) then return false,"Teach destination first" end
 if action=="cycle" then
  if cfg.workerRole~="main" and cfg.workerRole~="helper" then return false,"Choose MAIN or HELPER" end
  for _,r in ipairs({"stone","coal","output","corner1","corner2"}) do if not cfg.points[r] then return false,"Teach "..r.." first" end end
  local a,b=cfg.points.corner1,cfg.points.corner2
  if a.y~=b.y then return false,"Corners must be same height" end
  if cfg.workerRole=="main" then
   if not cfg.points.bone then return false,"Teach bone chest first" end
   local c=sourceBlock()
   if not c then return false,"Teach source_top first" end
   if c.y~=a.y-3 then return false,"Source_top height must match corners" end
   if not inside(a,b,c) then return false,"Source_top outside MAIN corners" end
  end
  if (math.abs(a.x-b.x)+1)*(math.abs(a.z-b.z)+1)>256 then return false,"Plot max 256 cells" end
 end
 local token=tostring(os.getComputerID())..":"..tostring(now())..":"..tostring(math.random(1,999999))
 waiting={action=action,role=role,controller=controller,token=token,at=now(),sent=now()}
 phase="Waiting airspace"
 rednet.send(controller,{v=1,kind="lock_request",farm=cfg.farm,token=token,purpose=action},PROTO)
 return true,"Requesting traffic lock"
end
local function checkStop()
 if critical then return end -- source restoration must finish before stopping
 if job and job.cancel then error("Stopped; return home",0) end
 if not controllerSeen or now()-controllerSeen>10000 then error("Controller lost; return home",0) end
 if job and job.airRequired and (not cfg.lease or cfg.lease.release or not controllerLock or controllerLock.owner~=os.getComputerID() or controllerLock.token~=cfg.lease.token) then error("Airspace lock lost; return home",0) end
end
local function releasePlot()
 cfg.parkedPlot=true; save()
 assert(plotSafe(),"Plot entry not safe")
 assert(cfg.lease,"Missing airspace lock")
 cfg.lease.release=true; save()
 job.airRequired=false; phase="Harvesting"
 tryRelease()
end
local function acquireAir()
 checkStop()
 phase="Waiting airspace"
 while cfg.lease do checkStop(); tryRelease(); sleep(0.2) end
 local token=tostring(os.getComputerID())..":"..now()..":"..math.random(1,999999)
 waiting={action="resume",controller=controller,token=token,at=now(),sent=now(),resume=true}
 rednet.send(controller,{v=1,kind="lock_request",farm=cfg.farm,token=token,purpose="resume"},PROTO)
 while waiting do checkStop(); sleep(0.2) end
 assert(job.airRequired and cfg.lease and not cfg.lease.release,"Airspace request failed")
 cfg.parkedPlot=nil; save()
 checkStop()
end
local function step(action)
 checkStop()
 local ok,err=move(action)
 if not ok then error("Blocked "..action..": "..tostring(err),0) end
 sleep(0)
end
local function follow(steps)
 for _,action in ipairs(steps) do step(action) end
end
local function moveTo(point,fromRole,toRole)
 checkStop()
 phase="To "..(toRole or "home")
 if sameAisle(fromRole,toRole) and same(pos,cfg.points[fromRole]) then
  -- Short chest-to-chest moves stay in the aisle; if blocked, climb over it.
  for _,action in ipairs(direct(pos,point)) do
   checkStop()
   local ok=move(action)
   if not ok then follow(airSteps(pos,point)); break end
   sleep(0)
  end
 else follow(airSteps(pos,point)) end
 assert(same(pos,point),"Navigation endpoint mismatch")
end
local function legCost(from,to,fromRole,toRole)
 local n=cost(airSteps(from,to))
 if sameAisle(fromRole,toRole) then
  -- An aisle obstruction might force a climb after part of the aisle move.
  n=n+cost(direct(from,to))
 end
 return n
end
local function travel(role,fn)
 assert(atHome(),"Start from home")
 moveTo(assert(cfg.points[role],"Missing point"),nil,role)
 if fn then fn() end
 moveTo(home,role,nil)
 assert(atHome(),"Return mismatch")
end
local function countItems(allowed)
 local n=0; for i=1,16 do local item=turtle.getItemDetail(i); if item and allowed[item.name] then n=n+item.count end end; return n
end
local function emptySlots()
 local n=0; for i=1,16 do if turtle.getItemCount(i)==0 then n=n+1 end end; return n
end
local function selectItem(allowed)
 for i=1,16 do local item=turtle.getItemDetail(i); if item and allowed[item.name] then turtle.select(i); return true end end
 return false
end
local stoneItem={["minecraft:stone"]=true}
local boneItem={["minecraft:bone_meal"]=true}
local growth={["minecraft:short_grass"]=true,["minecraft:grass"]=true,["minecraft:tall_grass"]=true,
 ["minecraft:moss_carpet"]=true,["minecraft:azalea"]=true,["minecraft:flowering_azalea"]=true}
local harvestItems={["minecraft:moss_block"]=true,["minecraft:moss_carpet"]=true,["minecraft:azalea"]=true,
 ["minecraft:flowering_azalea"]=true,["minecraft:wheat_seeds"]=true,["minecraft:short_grass"]=true,
 ["minecraft:grass"]=true,["minecraft:tall_grass"]=true}
local function chestMethods(role)
 local p=cfg.points[role]
 local side=p.side
 local inspect=({front="inspect",top="inspectUp",bottom="inspectDown"})[side]
 local suck=({front="suck",top="suckUp",bottom="suckDown"})[side]
 local drop=({front="drop",top="dropUp",bottom="dropDown"})[side]
 local ok,block=turtle[inspect]()
 assert(ok and block.name==p.block,"Taught chest changed: "..role)
 return turtle[suck],turtle[drop]
end
local function loadHere(role,allowed,target)
 if countItems(allowed)>=target then return end
 phase="Load "..role
 local suck,drop=chestMethods(role)
 while countItems(allowed)<target do
  checkStop()
  local slot=nil
  for i=1,16 do if turtle.getItemCount(i)==0 then slot=i; break end end
  assert(slot,"No free inventory slot")
  turtle.select(slot)
  local need=math.min(64,target-countItems(allowed))
  local ok,err=suck(need)
  assert(ok,"Supply unavailable: "..role.." "..tostring(err))
  local item=turtle.getItemDetail(slot)
  if not item or not allowed[item.name] then
   if item then drop() end
   error("Wrong items in "..role.." chest",0)
  end
 end
end
local function unloadHere()
 phase="Unload"
 local _,drop=chestMethods("output")
 for i=1,16 do
  checkStop()
  local item=turtle.getItemDetail(i)
  if item and harvestItems[item.name] then turtle.select(i); local ok=drop(); assert(ok and turtle.getItemCount(i)==0,"Output full") end
 end
end
-- Travel plane is exactly three blocks above the soil. Only known moss growth
-- may be removed in the two cells above the soil, never blocks on travel routes.
local function clearBelow()
 local ok,b=turtle.inspectDown()
 if ok then
  assert(growth[b.name],"Unexpected block above soil: "..b.name)
  local dug,why=turtle.digDown(); assert(dug,"Cannot cut growth: "..tostring(why))
 end
end
local function descend()
 clearBelow(); step("down"); clearBelow(); step("down")
end
local function ascend() step("up"); step("up") end
local function replaceStone()
 assert(selectItem(stoneItem),"Out of stone")
 local ok,why=turtle.placeDown(); assert(ok,"Stone placement failed: "..tostring(why))
end
local function harvestCell(source)
 assert(emptySlots()>=1,"Inventory full; unload before continuing")
 descend()
 local ok,b=turtle.inspectDown()
 local protected=source and pos.x==source.x and pos.z==source.z
 if protected then assert(ok and b.name=="minecraft:moss_block","Permanent source missing")
 elseif ok and b.name=="minecraft:moss_block" then
  -- Keep enough stone on hand before the irreversible dig. Replace immediately,
  -- before checking STOP or yielding control to the next movement.
  assert(countItems(stoneItem)>0,"Out of stone")
  local dug,why=turtle.digDown(); assert(dug,"Moss dig failed: "..tostring(why)); replaceStone()
 elseif not ok then replaceStone()
 elseif b.name~="minecraft:stone" then error("Unexpected soil: "..b.name,0) end
 ascend()
end
-- Temporary central source access. Dig only moss and an explicitly supported
-- lower block, then restore both before returning to the travel plane.
local mossItem={["minecraft:moss_block"]=true}
local lowerAllowed={["minecraft:stone"]=true,["minecraft:cobblestone"]=true,["minecraft:dirt"]=true,["minecraft:moss_block"]=true}
local function placeExact(name,method,inspect)
 local present,b=turtle[inspect]()
 if present then assert(b.name==name,"Restore blocked by "..b.name); return end
 assert(selectItem({[name]=true}),"Missing restoration block: "..name)
 local ok,why=turtle[method](); assert(ok,"Restore failed: "..tostring(why))
 local verified,block=turtle[inspect](); assert(verified and block.name==name,"Restore not verified")
end
local function clearAbove()
 local ok,b=turtle.inspectUp()
 if ok then
  assert(growth[b.name],"Unexpected block above source: "..b.name)
  local dug,why=turtle.digUp(); assert(dug,"Cannot clear source growth: "..tostring(why))
 end
end
local function restoreSource()
 local work=assert(cfg.sourceWork)
 local ground=work.y
 assert(cfg.trusted and not cfg.pending and pos.x==work.x and pos.z==work.z,"Source position uncertain")
 if pos.y==ground-1 then
  local present,b=turtle.inspectUp()
  if present then
   assert(b.name=="minecraft:moss_block","Unexpected block in exit")
   local ok,why=turtle.digUp(); assert(ok,"Cannot reopen moss: "..tostring(why))
  end
  step("up")
 end
 if pos.y==ground then
  if work.bottom then placeExact(work.bottom,"placeDown","inspectDown") end
  clearAbove(); step("up")
 end
 assert(pos.y==ground+1,"Unexpected source repair height")
 placeExact("minecraft:moss_block","placeDown","inspectDown")
 cfg.sourceWork=nil; save()
 -- Bone meal can spawn plants above the source; clear exit only.
 clearAbove(); step("up"); clearAbove(); step("up")
end
local function regrowSource()
 phase="Access source"
 descend()
 local ok,b=turtle.inspectDown()
 assert(ok and b.name=="minecraft:moss_block","Teach over permanent moss")
 assert(countItems(boneItem)>0 and countItems(stoneItem)>0,"Missing bone meal or spare stone")
 assert(emptySlots()>=2,"Need source restoration space")
 checkStop()
 cfg.sourceWork={x=pos.x,z=pos.z,y=pos.y-1}; save()
 critical=true
 local grew,err=pcall(function()
  local dug,why=turtle.digDown(); assert(dug,"Cannot open source: "..tostring(why))
  assert(countItems(mossItem)>0,"Source moss not collected")
  step("down")
  local present,lower=turtle.inspectDown()
  if present then
   assert(lowerAllowed[lower.name],"Unsupported block under source: "..lower.name)
   cfg.sourceWork.bottom=lower.name; save()
   local removed,reason=turtle.digDown(); assert(removed,"Cannot open lower block: "..tostring(reason))
   assert(countItems({[lower.name]=true})>0,"Missing lower restoration block")
  end
  step("down")
  placeExact("minecraft:moss_block","placeUp","inspectUp")
  if job and job.cancel then error("Stopped before growth",0) end
  phase="Grow moss"
  assert(selectItem(boneItem),"No bone meal")
  local before=countItems(boneItem)
  local placed,reason=turtle.placeUp()
  assert(placed and countItems(boneItem)<before,"Bone meal failed: "..tostring(reason or "Moss top must be air"))
 end)
 phase="Restore source"
 local repaired,repairErr=pcall(restoreSource)
 critical=false
 if not repaired then error("SOURCE REPAIR: "..tostring(repairErr),0) end
 if not grew then error(err,0) end
 checkStop()
end

local function grid(a,b)
 local cells={}
 local sx=a.x<=b.x and 1 or -1; local sz=a.z<=b.z and 1 or -1
 local z=a.z; local row=0
 while true do
  local first,last,inc=a.x,b.x,sx
  if row%2==1 then first,last,inc=b.x,a.x,-sx end
  local x=first
  while true do
   cells[#cells+1]={x=x,y=a.y,z=z,h=a.h}
   if x==last then break end; x=x+inc
  end
  if z==b.z then break end; z=z+sz; row=row+1
 end
 return cells
end
local function runJob(j)
 if j.action=="return" then
  cfg.parkedPlot=nil; save()
  assert(cfg.trusted,"Unknown position")
  local steps=airSteps(pos,home)
  refuel(cost(steps)+cfg.reserve)
  local f=turtle.getFuelLevel(); assert(f=="unlimited" or f>=cost(steps),"Not enough return fuel")
  phase="Returning home"; follow(steps); assert(atHome(),"Return mismatch"); return
 end
 assert(atHome(),"Not at home")
 if j.action=="test" then
  local steps=route(j.role); refuel(2*cost(steps)+cfg.reserve)
  local f=turtle.getFuelLevel(); assert(f=="unlimited" or f>=2*cost(steps)+cfg.reserve,"Not enough fuel for return")
  travel(j.role); return
 end
 local a,b,source=cfg.points.corner1,cfg.points.corner2,sourceBlock()
 local main=cfg.workerRole=="main"
 assert(main or cfg.workerRole=="helper","Select worker role")
 local cells=grid(a,b)
 local stoneNeeded=#cells+(main and 1 or 0)
 local supplies={}
 if countItems(harvestItems)>0 then supplies[#supplies+1]="output" end
 if countItems(stoneItem)<stoneNeeded then supplies[#supplies+1]="stone" end
 if main and countItems(boneItem)<1 then supplies[#supplies+1]="bone" end
 local function budget()
  local total=cfg.reserve+4*#cells+(#cells-1)
  local prev,prevRole=home,nil
  for _,r in ipairs(supplies) do
   total=total+legCost(prev,cfg.points[r],prevRole,r); prev=cfg.points[r]; prevRole=r
  end
  if #supplies>0 then total=total+legCost(prev,home,prevRole,nil) end
  prev=home
  if main then
   total=total+cost(airSteps(prev,cfg.points.source_top))+8
   prev=cfg.points.source_top
  end
  total=total+cost(airSteps(prev,a))+cost(airSteps(cells[#cells],cfg.points.output))+cost(airSteps(cfg.points.output,home))
  return total
 end
 local fuel=turtle.getFuelLevel()
 local required=budget()
 if fuel~="unlimited" then
  refuel(required)
  if turtle.getFuelLevel()<required then
   table.insert(supplies,1,"coal"); required=budget()
   assert(turtle.getFuelLevel()>=cost(airSteps(home,cfg.points.coal)),"Not enough fuel to reach coal")
  end
  assert(required<=turtle.getFuelLimit(),"Cycle exceeds fuel capacity")
 end
 -- One supply visit. No intermediate return to home.
 local prevRole=nil
 for _,r in ipairs(supplies) do
  moveTo(cfg.points[r],prevRole,r)
  if r=="output" then unloadHere()
  elseif r=="stone" then loadHere(r,stoneItem,stoneNeeded)
  elseif r=="bone" then loadHere(r,boneItem,1)
  elseif r=="coal" then
   local target=required-cost(airSteps(home,cfg.points.coal))
   refuel(target)
   if turtle.getFuelLevel()<target then
    local need=math.ceil((target-turtle.getFuelLevel())/80)
    loadHere(r,fuelItems,need); refuel(target)
   end
   assert(turtle.getFuelLevel()>=target,"Not enough coal for cycle")
  end
  prevRole=r
 end
 if #supplies>0 then moveTo(home,prevRole,nil) end
 assert(emptySlots()>=7,"Need 7 free slots for harvest")
 if main then moveTo(cfg.points.source_top,nil,"source_top"); regrowSource() end
 moveTo(a,nil,"corner1")
 releasePlot()
 for i,cell in ipairs(cells) do
  checkStop()
  follow(direct(pos,cell))
  phase="Harvest "..i.."/"..#cells
  harvestCell(source)
 end
 acquireAir()
 if countItems(harvestItems)>0 then moveTo(cfg.points.output,nil,"output"); unloadHere() end
 moveTo(home,nil,nil)
 assert(atHome(),"Return mismatch")
end

local notice=cfg.sourceWork and "SOURCE REPAIR REQUIRED" or cfg.trusted and "Ready" or "Teach home / rehome"
local function status()
 local used,coal=0,0
 for i=1,16 do local item=turtle.getItemDetail(i); if item then used=used+1; if fuelItems[item.name] then coal=coal+item.count end end end
 return {v=1,kind="worker",version=VERSION,release=RELEASE,rebootSupported=true,farm=cfg.farm,name=cfg.name,home=cfg.home==true,trusted=cfg.trusted==true,
  pos=clonePos(),points=cfg.points,fuel=turtle.getFuelLevel(),limit=turtle.getFuelLimit(),reserve=cfg.reserve,
  distance=homeDistance(),coal=coal,used=used,notice=notice,atHome=atHome(),phase=phase,busy=job~=nil or waiting~=nil,
  routes=routeSummary(),recording=recording and recording.role,recorded=recording and #recording.steps or 0,
  lastResult=lastResult,lease=cfg.lease~=nil,plotSafe=plotSafe() or false,airspace=job and job.airRequired or false,workerRole=cfg.workerRole or "unset",sourceRepair=cfg.sourceWork~=nil}
end
local function broadcast() rednet.broadcast(status(),PROTO) end
local function execute(action,role,side,sender)
 if action=="stop" then
  if job then job.cancel=true end
  if waiting then waiting.cancel=true end
  recording=nil
  return true,"Stop requested"
 end
 if job or waiting then return false,"Worker busy; STOP first" end
 if action=="reboot" then
  if not atHome() or cfg.lease or cfg.pending or cfg.sourceWork or cfg.parkedPlot or recording or critical then return false,"Return home and release lock" end
  if not controllerSeen or now()-controllerSeen>6500 or controllerAuto~=false or controllerLock then return false,"Controller online; Auto off; lane clear" end
  save(); rebootRequested=true; return true,"Rebooting turtle"
 end
 if action=="copy_chests" then
  if sender~=controller or not controllerSeen or now()-controllerSeen>6500 then return false,"Controller not verified" end
  return copyChests(role)
 end
 if action=="set_role" then
  if not atHome() or cfg.lease or cfg.sourceWork or recording or controllerAuto then return false,"Auto off; worker at home required" end
  if role~="main" and role~="helper" then return false,"Invalid role" end
  cfg.workerRole=role; save(); return true,"Role: "..role
 end
 if movement[action] or action=="teach" then
  if controllerAuto then return false,"Disable AUTO before manual drive" end
  if controllerLock and controllerLock.owner~=os.getComputerID() and controllerSeen and now()-controllerSeen<6500 then return false,"Other turtle has traffic lock" end
 end
 if movement[action] then if cfg.parkedPlot then cfg.parkedPlot=nil; save() end; local ok,msg=move(action); tryRelease(); return ok,msg
 elseif action=="record" or action=="save_route" or action=="cancel_record" then return false,"Airspace navigation; no recording"
 elseif action=="test" or action=="cycle" or action=="return" then return requestJob(action,role)
 elseif action=="teach" then return teach(role,side)
 elseif action=="refuel" then return refuel()
 
 else return false,"Unknown action" end
end
-- Refuse duplicate requests even if the client repeats the packet.
local recent,order={},{}
local function reply(sender,m)
 if type(m.request)~="string" or #m.request>100 then return end
 local key=tostring(sender)..":"..m.request
 local ack=recent[key]
 if not ack then
  local ran,ok,msg=pcall(execute,m.action,m.role,m.side,sender)
  if not ran then if cfg.pending then cfg.trusted=false; cfg.pending=nil; save() end; msg=tostring(ok); ok=false end
  notice=tostring(msg)
  ack={v=1,kind="ack",farm=cfg.farm,request=m.request,ok=ok==true,message=notice}
  recent[key]=ack; order[#order+1]=key
  if #order>64 then recent[table.remove(order,1)]=nil end
 end
 rednet.send(sender,ack,PROTO); rednet.send(sender,status(),PROTO); broadcast()
end
local roleIndex,sideIndex=1,1
local localConfirm
local teachRoles={"home","rehome","stone","coal","bone","output","corner1","corner2","source_top","neutral"}
local function draw()
 term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear()
 local w,h=term.getSize()
 local function line(y,s,fg,bg)
  if y>h then return end
  term.setCursorPos(1,y); term.setTextColor(fg or colors.white); term.setBackgroundColor(bg or colors.black)
  term.write((s..string.rep(" ",w)):sub(1,w))
 end
 line(1," TGt | TURTLE "..cfg.name,colors.white,colors.red)
 line(2,cfg.farm.." #"..os.getComputerID().." "..(cfg.workerRole or "unset"))
 line(3,cfg.trusted and ("Pos "..pos.x..","..pos.y..","..pos.z.." "..heading[pos.h+1]) or "POSITION UNKNOWN",cfg.trusted and colors.lime or colors.orange)
 local s=status()
 line(4,"Fuel "..s.fuel.." / "..s.limit,type(s.fuel)=="number" and s.fuel<=s.reserve+(s.distance or 0) and colors.orange or colors.white)
 line(5,"Coal "..s.coal.." Slots "..s.used.."/16")
 line(6,"Home min "..tostring(s.distance or "?").." Reserve "..s.reserve)
 line(7," W/S move  A/D turn  Up/Dn height")
 line(8," X: stop  Q: quit | "..phase)
 line(9," T: point "..teachRoles[roleIndex],colors.white,colors.blue)
 line(10," B: side "..directions[sideIndex])
 line(11," Enter: save point | Airspace")
 line(12," G:test H:home C:cycle F:fuel")
 line(13,notice,colors.yellow)
end
local function localCommand(a,r,s)
 local ok,msg=execute(a,r,s); notice=tostring(msg); broadcast()
end
local keymap={[keys.w]="forward",[keys.s]="back",[keys.a]="left",[keys.d]="right",[keys.up]="up",[keys.down]="down"}
broadcast()
local function ui()
local timer=os.startTimer(2)
while true do
 draw()
 local e,a,b,c=os.pullEvent()
 if e=="timer" and a==timer then
  if waiting then
   if not controllerSeen or now()-controllerSeen>10000 then
    waiting=nil; phase="Fault"; notice="Airspace controller lost"
   elseif now()-waiting.sent>=1800 then
    waiting.sent=now()
    rednet.send(waiting.controller,{v=1,kind="lock_request",farm=cfg.farm,token=waiting.token,purpose=waiting.action},PROTO)
   end
  end
  tryRelease(); broadcast(); timer=os.startTimer(2)
 elseif e=="rednet_message" and c==PROTO and type(b)=="table" and b.v==1 then
  if b.kind=="discover" and (not b.farm or b.farm==cfg.farm) then rednet.send(a,status(),PROTO)
  elseif b.kind=="command" and b.farm==cfg.farm then reply(a,b); if rebootRequested then return end
  elseif b.farm==cfg.farm and b.kind=="controller" and b.version==VERSION then
   if not controller or a==controller or now()-(controllerSeen or 0)>6500 then controller=a; controllerSeen=now(); controllerLock=b.lock; controllerAuto=b.auto end
  elseif b.farm==cfg.farm and b.kind=="lock_reply" and waiting and a==waiting.controller and b.token==waiting.token then
   local w=waiting
   if b.ok then
    waiting=nil
    cfg.lease={controller=a,token=b.token}; controllerLock={owner=os.getComputerID(),token=b.token}; save()
    if w.cancel or (w.resume and (not job or job.cancel)) then
     if atHome() or plotSafe() then cfg.lease.release=true; save() end
     phase="Idle"; notice="Cancelled"; tryRelease()
    elseif w.resume then job.airRequired=true; phase="Leaving plot"; notice="Airspace granted"
    else job={action=w.action,role=w.role,airRequired=true}; phase="Starting"; notice="Job accepted" end
   elseif b.retry and not w.cancel then phase="Waiting airspace"; notice=b.message or "Airspace busy"
   else waiting=nil; phase="Fault"; lastResult=b.message or "Traffic denied"; notice=lastResult end
  elseif b.farm==cfg.farm and b.kind=="released" and cfg.lease and a==cfg.lease.controller and b.token==cfg.lease.token then
   cfg.lease=nil; save()
  end
 elseif e=="key" and not b then
  if a==keys.q and not job and not waiting then break
  elseif a==keys.q then notice="STOP job before quit"
  elseif keymap[a] then localConfirm=nil; localCommand(keymap[a])
  elseif a==keys.t then localConfirm=nil; roleIndex=roleIndex%#teachRoles+1
  elseif a==keys.b then sideIndex=sideIndex%#directions+1
  elseif a==keys.enter then
   local role=teachRoles[roleIndex]
   if (role=="home" or role=="rehome") and (not localConfirm or os.epoch("utc")-localConfirm>5000) then
    localConfirm=os.epoch("utc"); notice="At home? Enter again"
   else localConfirm=nil; localCommand("teach",role,directions[sideIndex]) end
  elseif a==keys.g then localCommand("test",teachRoles[roleIndex])
  elseif a==keys.h then localCommand("return",teachRoles[roleIndex])
  elseif a==keys.c then localCommand("cycle")
  elseif a==keys.f then localCommand("refuel")
  elseif a==keys.x then localCommand("stop") end
 end
end
end
local function runner()
 while true do
  if job then
   local j=job
   local ok,err=pcall(runJob,j)
   if cfg.pending then cfg.trusted=false; cfg.pending=nil; save() end
   critical=false
   if waiting and waiting.resume then waiting.cancel=true end
   lastResult=ok and "Done" or tostring(err):gsub("^.-:%d+: ","")
   notice=lastResult
   phase=ok and "Done" or "Fault"
   job=nil
   tryRelease(); broadcast()
  end
  sleep(0.1)
 end
end
parallel.waitForAny(ui,runner)
if rebootRequested then sleep(0.25); os.reboot() end
term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear(); term.setCursorPos(1,1)
