-- TGt CraftOS Bone remote v0.4.2 (Pocket or PC)
local VERSION,COMPAT,PROTO="0.4.2","0.4.0","tgt.bone.v1"
local args={...}
local opened=false
for _,n in ipairs(peripheral.getNames()) do
 if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then rednet.open(n); opened=true end
end
assert(opened,"Wireless modem required")
local farms,workers,controllers={},{},{}
local farm=args[1]
local fixed=farm~=nil
local workerIndex=1
local page=fixed and "farm" or "picker"
local farmIndex,farmOffset=1,0
local roleIndex,sideIndex=1,1
local roles={"home","rehome","stone","coal","bone","output","corner1","corner2","source_top","neutral"}
local routeRoles={"stone","coal","bone","output","corner1","corner2","source_top","neutral"}
local routeIndex=1
local sides={"front","top","bottom"}
local stockRoles={{"Stone","stone"},{"Coal","coal"},{"Bone meal","bone"},{"Harvest","output"}}
local headings={"F","R","B","L"}
local pending,confirm
local seq=0
local notice="Discovering farms..."
local hits={}
local function now() return os.epoch("utc") end
local function online(n) return n and now()-n.seen<6500 end
local function farmIds()
 local ids={}; for id in pairs(farms) do ids[#ids+1]=id end; table.sort(ids); return ids
end
local function workerIds()
 local ids={}
 for id,n in pairs(workers) do if n.data.farm==farm then ids[#ids+1]=id end end
 table.sort(ids); return ids
end
local function current()
 local ids=workerIds()
 if #ids==0 then return end
 workerIndex=math.max(1,math.min(workerIndex,#ids))
 return workers[ids[workerIndex]],ids[workerIndex],#ids
end
local function farmName(id)
 local number=id:match("^[Bb][Oo][Nn][Ee][_-]?(%d+)$")
 return number and "BONE "..number or id
end
local function chooseFarm(id)
 if not id or fixed then return end
 farm=id; workerIndex=1; roleIndex=1; routeIndex=1
 page="farm"; confirm=nil; pending=nil; notice="Selected "..farmName(id)
end
local function showFarms()
 if fixed then return end
 local ids=farmIds()
 for i,id in ipairs(ids) do if id==farm then farmIndex=i end end
 page="picker"; confirm=nil; pending=nil; notice="Select a farm"
end
local function nextWorker()
 local ids=workerIds()
 if #ids>0 then workerIndex=workerIndex%#ids+1; confirm=nil; roleIndex=1 end
end
local function send(action,role,side,target)
 local n,id=current()
 if target then n,id=workers[target],target end
 if pending and action~="stop" then notice="Waiting for reply"; return end
 if not online(n) then notice="Turtle offline"; return end
 if n.data.version~=COMPAT then notice="Update turtleworker"; return end
 seq=seq+1
 local request=tostring(os.getComputerID())..":"..tostring(now())..":"..seq
 if rednet.send(id,{v=1,kind="command",farm=farm,action=action,role=role,side=side,request=request},PROTO) then
  pending={id=id,request=request,at=now()}; notice="Sent: "..action
 else notice="Send failed" end
end
local function farmCommand(action)
 if pending and action~="stop_all" then notice="Waiting for reply"; return end
 local ctl=controllers[farm or ""]
 if not online(ctl) or ctl.data.version~=COMPAT then notice="Controller offline/update"; return end
 seq=seq+1
 local request=tostring(os.getComputerID())..":"..now()..":"..seq
 rednet.send(ctl.id,{v=1,kind="farm_command",farm=farm,action=action,request=request},PROTO)
 pending={id=ctl.id,request=request,at=now()}; notice="Sent "..action
end
local function teach()
 local n,id=current()
 if not online(n) then notice="Turtle offline"; return end
 local role=roles[roleIndex]
 -- Require two deliberate presses for redefining the reference position.
 if role=="home" or role=="rehome" then
  if not confirm or confirm.id~=id or confirm.role~=role or now()-confirm.at>5000 then
   confirm={id=id,role=role,at=now()}; notice="At home? Save again"; return
  end
 end
 confirm=nil; send("teach",role,sides[sideIndex])
end
local function jog(action) confirm=nil; send(action) end
local function startCycle()
 local n,id=current()
 if not online(n) then notice="Turtle offline"; return end
 if not confirm or confirm.id~=id or confirm.role~="cycle" or now()-confirm.at>5000 then
  confirm={id=id,role="cycle",at=now()}; notice="Confirm harvest cycle"; return
 end
 confirm=nil; send("cycle")
end
local function rebootTarget(id,isController)
 local target=isController and controllers[farm] or workers[id]
 if not online(target) then notice="Target offline"; return end
 if not target.data.rebootSupported then notice="Update target first"; return end
 if pending then notice="Waiting for reply"; return end
 if not confirm or confirm.id~=id or confirm.role~="reboot" or now()-confirm.at>5000 then
  confirm={id=id,role="reboot",at=now()};notice="Confirm reboot #"..id;return
 end
 confirm=nil
 if isController then farmCommand("reboot") else send("reboot",nil,nil,id) end
end
local function backPage()
 if page=="reboot" then page="farm" elseif page=="route" then page="drive" elseif page=="drive" then page="farm"
 elseif page=="farm" and not fixed then showFarms() else page="exit" end
 confirm=nil
end
local function draw()
 local w,h=term.getSize()
 local half=math.floor(w/2)
 term.setBackgroundColor(colors.black); term.clear(); hits={}
 local function put(x,y,width,s,fg,bg)
  if y<1 or y>h or width<1 then return end
  term.setCursorPos(x,y); term.setTextColor(fg or colors.white); term.setBackgroundColor(bg or colors.black)
  term.write((tostring(s)..string.rep(" ",width)):sub(1,width))
 end
 local function btn(x,y,width,s,fn,bg)
  put(x,y,width,s,colors.white,bg or colors.gray); hits[#hits+1]={x=x,y=y,w=width,fn=fn}
 end
 local n,id,num=current(); local d=n and n.data
 put(1,1,w," TGt | BONE v"..VERSION,colors.white,colors.red)
 if page=="picker" then
  put(1,2,w," SELECT BONE FARM",colors.white,colors.blue)
  local ids=farmIds(); local count=math.max(1,h-6)
  farmIndex=math.max(1,math.min(farmIndex,#ids))
  farmOffset=math.max(0,math.min(farmOffset,math.max(0,#ids-count)))
  if farmIndex<=farmOffset then farmOffset=farmIndex-1 end
  if farmIndex>farmOffset+count then farmOffset=farmIndex-count end
  for i=1,count do
   local j=i+farmOffset; local key=ids[j]
   if key then
    local ctl=controllers[key]; local active=online(ctl)
    local name=farmName(key)
    btn(1,i+3,w,(j==farmIndex and "> " or "  ")..name.." "..(active and "ONLINE" or "OFFLINE"),function() chooseFarm(key) end,active and colors.green or colors.gray)
   end
  end
  if #ids==0 then put(1,4,w," Searching for farms...",colors.lightGray) end
 elseif page=="farm" then
  if fixed then put(1,2,w," FARM: "..farmName(farm),colors.white,colors.blue)
  else btn(1,2,w," < "..farmName(farm).." | FARMS",showFarms,colors.blue) end
  local ctl=controllers[farm or ""]
  put(1,3,w,online(ctl) and " Controller ONLINE" or " Controller OFFLINE",online(ctl) and colors.lime or colors.orange)
  btn(1,4,w," REBOOT SYSTEMS >",function() page="reboot"; confirm=nil end,colors.orange)
  for i,r in ipairs(stockRoles) do
   local s=online(ctl) and ctl.data.stocks and ctl.data.stocks[r[2]]
   put(1,4+i,w," "..r[1]..": "..(s and s.ready and tostring(s.count) or "--"),colors.white,i%2==0 and colors.gray or colors.black)
  end
  local enabled=online(ctl) and ctl.data.auto
  btn(1,9,half,enabled and " AUTO OFF" or " START AUTO",function() farmCommand(enabled and "auto_off" or "auto_start") end,enabled and colors.green or colors.gray)
  btn(half+1,9,w-half," STOP ALL",function() farmCommand("stop_all") end,colors.red)
  put(1,10,w," TURTLES",colors.white,colors.blue)
  if d then
   btn(1,11,w," "..d.name.." #"..id.." ("..workerIndex.."/"..num..")",nextWorker,online(n) and colors.green or colors.gray)
   put(1,12,w," Fuel "..tostring(d.fuel).." / "..tostring(d.limit))
   put(1,13,w,d.sourceRepair and " SOURCE REPAIR REQUIRED" or d.trusted and (" "..(d.phase or "Calibrated")) or " Teach home / rehome",d.trusted and not d.sourceRepair and colors.lime or colors.orange)
   btn(1,14,half," Set MAIN",function() send("set_role","main") end,d.workerRole=="main" and colors.green or colors.gray)
   btn(half+1,14,w-half," Set HELPER",function() send("set_role","helper") end,d.workerRole=="helper" and colors.green or colors.gray)
   btn(1,15,w," TEACH / DRIVE >",function() page="drive" end,colors.blue)
   btn(1,16,w," AIRSPACE / HARVEST >",function() page="route" end,colors.blue)
  else put(1,11,w," Waiting for workers...")
  end
  put(1,17,w,online(ctl) and tostring(ctl.data.autoNotice or "") or "Controller offline",colors.lightGray)
 elseif page=="reboot" then
  btn(1,2,w," < "..farmName(farm).." | FARM",backPage,colors.blue)
  put(1,4,w," Auto OFF; both turtles home",colors.lightGray)
  local ctl=controllers[farm]
  if ctl then
   btn(1,6,w,confirm and confirm.id==ctl.id and " CONFIRM CONTROLLER" or " REBOOT CONTROLLER #"..ctl.id,function() rebootTarget(ctl.id,true) end,colors.orange)
  else put(1,6,w," Controller offline",colors.gray) end
  local ids=workerIds()
  for i,id in ipairs(ids) do
   local n=workers[id]
   btn(1,7+i,w,confirm and confirm.id==id and " CONFIRM #"..id or (" REBOOT "..n.data.name.." #"..id),function() rebootTarget(id,false) end,online(n) and colors.orange or colors.gray)
  end
 elseif page=="drive" then
  btn(1,2,w," < "..(farm or "?").." | FARM",function() page="farm"; confirm=nil end,colors.blue)
  if d then
   btn(1,3,w," "..d.name.." #"..id.." ("..workerIndex.."/"..num..")",nextWorker,online(n) and colors.green or colors.gray)
   local p=d.pos or {}
   put(1,4,w,d.trusted and (" Pos "..p.x..","..p.y..","..p.z.." "..(headings[(p.h or 0)+1] or "?")) or " POSITION UNKNOWN",d.trusted and colors.lime or colors.orange)
   put(1,5,w," Fuel "..tostring(d.fuel).." Coal "..tostring(d.coal),type(d.fuel)=="number" and d.fuel<=(d.reserve or 0)+(d.distance or 0) and colors.orange or colors.white)
   put(1,6,w," Home min "..tostring(d.distance or "?").." / Res "..tostring(d.reserve))
   btn(1,7,half," Forward",function() jog("forward") end)
   btn(half+1,7,w-half," Back",function() jog("back") end)
   btn(1,8,half," Turn L",function() jog("left") end)
   btn(half+1,8,w-half," Turn R",function() jog("right") end)
   btn(1,9,half," Up",function() jog("up") end)
   btn(half+1,9,w-half," Down",function() jog("down") end)
   btn(1,10,half," Refuel",function() send("refuel") end,colors.blue)
   btn(half+1,10,w-half," STOP",function() send("stop") end,colors.red)
   local role=roles[roleIndex]
   local saved=role=="home" or role=="rehome"
   if saved then saved=d.home else saved=d.points and d.points[role]~=nil end
   btn(1,12,w," Point: "..role..(saved and " [SET]" or " [NEW]"),function() roleIndex=roleIndex%#roles+1; confirm=nil end,colors.blue)
   btn(1,13,w," Access: "..sides[sideIndex],function() sideIndex=sideIndex%#sides+1; confirm=nil end)
   btn(1,14,w,confirm and " CONFIRM AT HOME" or " SAVE POINT HERE",teach,confirm and colors.orange or colors.green)
   local points=d.points or {}
   local marks=""
   for _,r in ipairs({"stone","coal","bone","output"}) do marks=marks..r:sub(1,1):upper()..(points[r] and "+" or "-").." " end
   put(1,15,w," "..marks.."H"..(d.home and "+" or "-"),colors.lightGray)
   btn(1,16,w," AIRSPACE / HARVEST >",function() page="route"; confirm=nil end,colors.blue)
   put(1,17,w," W/S A/D Up/Down",colors.lightGray)
  else put(1,4,w," No turtle selected") end
 elseif page=="route" then
  btn(1,2,w," < "..(farm or "?").." | DRIVE",backPage,colors.blue)
  if d then
   btn(1,3,w," "..d.name.." #"..id.." ("..workerIndex.."/"..num..")",nextWorker,online(n) and colors.green or colors.gray)
   put(1,4,w," "..(d.phase or "Idle").." | Fuel "..tostring(d.fuel))
   local role=routeRoles[routeIndex]
   local r=d.routes and d.routes[role]
   btn(1,5,w," Target: "..role,function() routeIndex=routeIndex%#routeRoles+1; confirm=nil end,colors.blue)
   put(1,6,w,r and (" Airspace | "..r.cost.." fuel") or " Teach point first",colors.lightGray)
   btn(1,7,w," COPY MAIN CHESTS",function() farmCommand("copy_chests") end,colors.blue)
   btn(1,8,half," Forward",function() jog("forward") end)
   btn(half+1,8,w-half," Back",function() jog("back") end)
   btn(1,9,half," Turn L",function() jog("left") end)
   btn(half+1,9,w-half," Turn R",function() jog("right") end)
   btn(1,10,half," Up",function() jog("up") end)
   btn(half+1,10,w-half," Down",function() jog("down") end)
   btn(1,11,half," Test trip",function() send("test",role) end,colors.blue)
   btn(half+1,11,w-half," Go home",function() send("return",role) end,colors.blue)
   btn(1,12,w," STOP",function() send("stop") end,colors.red)
   btn(1,14,w,confirm and confirm.role=="cycle" and " CONFIRM HARVEST" or (d.workerRole=="main" and " GROW + HARVEST" or " HARVEST ONLY"),startCycle,confirm and confirm.role=="cycle" and colors.orange or colors.green)
   put(1,15,w,d.atHome and " At home" or d.plotSafe and " In plot | lane clear" or d.airspace and " Airspace reserved" or " Away from home",(d.atHome or d.plotSafe) and colors.lime or colors.orange)
   put(1,16,w," "..tostring(d.lastResult or ""),colors.lightGray)
   put(1,17,w," G:test H:home",colors.lightGray)
  else put(1,4,w," No turtle selected") end
 end
 put(1,h-2,w,notice,colors.yellow)
 put(1,h-1,w,pending and " Waiting for response..." or (page=="picker" and " Up/Down | Enter to select" or page=="drive" and " T: point B: side Enter:save" or page=="route" and " C: cycle  X: stop" or " Click turtle to switch"),colors.lightGray)
 btn(1,h,w,(page=="picker" or (page=="farm" and fixed)) and " EXIT (Q)" or " < BACK (Q)",backPage,colors.gray)
end
local moves={[keys.w]="forward",[keys.s]="back",[keys.a]="left",[keys.d]="right",[keys.up]="up",[keys.down]="down"}
rednet.broadcast({v=1,kind="discover",farm=farm},PROTO)
local timer=os.startTimer(1)
while page~="exit" do
 draw()
 local e,a,b,c=os.pullEvent()
 if e=="timer" and a==timer then
  if pending and now()-pending.at>4000 then pending=nil; notice="No reply; check position" end
  if confirm and now()-confirm.at>5000 then confirm=nil; notice="Confirmation expired" end
  rednet.broadcast({v=1,kind="discover",farm=fixed and farm or nil},PROTO); timer=os.startTimer(1)
 elseif e=="rednet_message" and c==PROTO and type(b)=="table" and b.v==1 then
  if type(b.farm)=="string" and (not fixed or b.farm==farm) then
   if b.kind=="controller" and type(b.stocks)=="table" then controllers[b.farm]={data=b,seen=now(),id=a}; farms[b.farm]=true
   elseif b.kind=="worker" and type(b.name)=="string" then workers[a]={data=b,seen=now()}; farms[b.farm]=true
   elseif b.kind=="ack" and pending and a==pending.id and b.request==pending.request then
    pending=nil; notice=(b.ok and "" or "! ")..tostring(b.message or "Reply")
   end
   if page=="picker" and (b.kind=="controller" or b.kind=="worker") then notice="Select a farm" end
  end
 elseif e=="mouse_click" and a==1 then
  for _,hit in ipairs(hits) do if c==hit.y and b>=hit.x and b<hit.x+hit.w then hit.fn(); break end end
 elseif e=="key" and not b then
  if a==keys.q then backPage()
  elseif page=="picker" then
   local ids=farmIds()
   if a==keys.up then farmIndex=math.max(1,farmIndex-1)
   elseif a==keys.down then farmIndex=math.min(#ids,farmIndex+1)
   elseif a==keys.enter then chooseFarm(ids[farmIndex]) end
  elseif a==keys.r and page=="farm" then page="reboot"; confirm=nil
  elseif page=="reboot" then -- Use the explicitly labelled targets.
  elseif a==keys.n then nextWorker()
  elseif a==keys.m then showFarms()
  elseif page=="farm" and a==keys.enter and current() then page="drive"
  elseif page=="farm" and a==keys.x then farmCommand("stop_all")
  elseif page=="farm" and a==keys.c then local ctl=controllers[farm or ""]; farmCommand(ctl and ctl.data.auto and "auto_off" or "auto_start")
  elseif page=="route" then
   local role=routeRoles[routeIndex]
   if moves[a] then jog(moves[a])
   elseif a==keys.t then routeIndex=routeIndex%#routeRoles+1; confirm=nil
   elseif a==keys.g then send("test",role)
   elseif a==keys.h then send("return",role)
   elseif a==keys.c then startCycle()
   elseif a==keys.x then send("stop") end
  elseif page=="drive" then
   if moves[a] then jog(moves[a])
   elseif a==keys.t then roleIndex=roleIndex%#roles+1; confirm=nil
   elseif a==keys.b then sideIndex=sideIndex%#sides+1; confirm=nil
   elseif a==keys.enter then teach()
   elseif a==keys.f then send("refuel")
   elseif a==keys.x then send("stop") end
  end
 end
end
term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear(); term.setCursorPos(1,1)
