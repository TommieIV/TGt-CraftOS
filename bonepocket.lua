-- TGt CraftOS Bone remote v0.1.0 (Pocket or PC)
local VERSION,PROTO="0.1.0","tgt.bone.v1"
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
local page="farm"
local roleIndex,sideIndex=1,1
local roles={"home","rehome","stone","coal","bone","output","corner1","corner2"}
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
local function nextFarm()
 if fixed then return end
 local ids=farmIds(); if #ids==0 then return end
 local index=0; for i,id in ipairs(ids) do if id==farm then index=i end end
 farm=ids[index%#ids+1]; workerIndex=1; page="farm"; confirm=nil
end
local function nextWorker()
 local ids=workerIds()
 if #ids>0 then workerIndex=workerIndex%#ids+1; confirm=nil; roleIndex=1 end
end
local function send(action,role,side)
 local n,id=current()
 if pending then notice="Waiting for reply"; return end
 if not online(n) then notice="Turtle offline"; return end
 if n.data.version~=VERSION then notice="Update turtleworker"; return end
 seq=seq+1
 local request=tostring(os.getComputerID())..":"..tostring(now())..":"..seq
 if rednet.send(id,{v=1,kind="command",farm=farm,action=action,role=role,side=side,request=request},PROTO) then
  pending={id=id,request=request,at=now()}; notice="Sent: "..action
 else notice="Send failed" end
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
 if page=="farm" then
  btn(1,2,w," FARM: "..(farm or "Searching")..(fixed and "" or " >"),nextFarm,colors.blue)
  local ctl=controllers[farm or ""]
  put(1,3,w,online(ctl) and " Controller ONLINE" or " Controller OFFLINE",online(ctl) and colors.lime or colors.orange)
  for i,r in ipairs(stockRoles) do
   local s=online(ctl) and ctl.data.stocks and ctl.data.stocks[r[2]]
   put(1,4+i,w," "..r[1]..": "..(s and s.ready and tostring(s.count) or "--"),colors.white,i%2==0 and colors.gray or colors.black)
  end
  put(1,10,w," TURTLES",colors.white,colors.blue)
  if d then
   btn(1,11,w," "..d.name.." #"..id.." ("..workerIndex.."/"..num..")",nextWorker,online(n) and colors.green or colors.gray)
   put(1,12,w," Fuel "..tostring(d.fuel).." / "..tostring(d.limit))
   put(1,13,w,d.trusted and " Calibrated" or " Teach home / rehome",d.trusted and colors.lime or colors.orange)
   btn(1,15,w," TEACH / DRIVE >",function() page="drive" end,colors.blue)
  else put(1,11,w," Waiting for workers...")
  end
  put(1,17,w,"N: next turtle  M: farm",colors.lightGray)
 else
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
   put(1,16,w," "..marks.."H"..(d.home and "+" or "-"),colors.lightGray)
   put(1,17,w," W/S A/D Up/Down",colors.lightGray)
  else put(1,4,w," No turtle selected") end
 end
 put(1,h-2,w,notice,colors.yellow)
 put(1,h-1,w,pending and " Waiting for response..." or (page=="drive" and " T: point B: side Enter:save" or " Click turtle to switch"),colors.lightGray)
 btn(1,h,w,page=="drive" and " < BACK (Q)" or " EXIT (Q)",function() if page=="drive" then page="farm"; confirm=nil else page="exit" end end,colors.gray)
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
   if b.kind=="controller" and type(b.stocks)=="table" then controllers[b.farm]={data=b,seen=now()}; farms[b.farm]=true
   elseif b.kind=="worker" and type(b.name)=="string" then workers[a]={data=b,seen=now()}; farms[b.farm]=true
   elseif b.kind=="ack" and pending and a==pending.id and b.request==pending.request then
    pending=nil; notice=(b.ok and "" or "! ")..tostring(b.message or "Reply")
   end
   if not farm and (b.kind=="controller" or b.kind=="worker") then farm=b.farm; notice="Farm discovered" end
  end
 elseif e=="mouse_click" and a==1 then
  for _,hit in ipairs(hits) do if c==hit.y and b>=hit.x and b<hit.x+hit.w then hit.fn(); break end end
 elseif e=="key" and not b then
  if a==keys.q then if page=="drive" then page="farm"; confirm=nil else page="exit" end
  elseif a==keys.n then nextWorker()
  elseif a==keys.m then nextFarm()
  elseif page=="farm" and a==keys.enter and current() then page="drive"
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
