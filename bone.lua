-- TGt CraftOS bone controller v0.4.1
local VERSION,RELEASE,PROTO,PATH="0.4.0","0.4.1","tgt.bone.v1",".bone.cfg"
local args={...}
local roles={"stone","coal","bone","output"}
local names={stone="Stone",coal="Coal",bone="Bone meal",output="Harvest"}
local filters={stone={["minecraft:stone"]=true},coal={["minecraft:coal"]=true,["minecraft:charcoal"]=true},bone={["minecraft:bone_meal"]=true}}
local function readConfig()
 for _,p in ipairs({PATH,PATH..".bak"}) do
  local f=fs.open(p,"r")
  if f then local d=textutils.unserialize(f.readAll()); f.close(); if type(d)=="table" and type(d.farm)=="string" and type(d.bindings)=="table" then return d end end
 end
 return {farm="bone001",bindings={}}
end
local cfg=readConfig()
local function save()
 local f=assert(fs.open(PATH..".tmp","w")); f.write(textutils.serialize(cfg)); f.close()
 if fs.exists(PATH) then if fs.exists(PATH..".bak") then fs.delete(PATH..".bak") end; fs.move(PATH,PATH..".bak") end
 fs.move(PATH..".tmp",PATH)
end
local function inventories()
 local result={}
 for _,n in ipairs(peripheral.getNames()) do
  local ok,methods=pcall(peripheral.getMethods,n)
  if ok and methods then
   local hasList,hasSize=false,false
   for _,m in ipairs(methods) do if m=="list" then hasList=true elseif m=="size" then hasSize=true end end
   if hasList and hasSize then result[#result+1]=n end
  end
 end
 table.sort(result); return result
end
local function setup()
 if cfg.lock then print("Clear traffic lock before config"); sleep(2); return end
 term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear(); term.setCursorPos(1,1)
 print("TGt | BONE setup")
 write("Farm ["..cfg.farm.."]: "); local s=read()
 if s~="" then
  if #s>24 or not s:match("^[%w_-]+$") then print("Invalid farm name"); sleep(1); return end
  cfg.farm=s
 end
 local inv=inventories()
 print("Connected inventories:")
 for i,n in ipairs(inv) do
  local ok,list=pcall(peripheral.call,n,"list")
  local sample={}
  if ok and type(list)=="table" then
   for _,item in pairs(list) do if type(item)=="table" and item.name then sample[#sample+1]=item.name:gsub("^minecraft:","") end end
  end
  table.sort(sample)
  print(i..". "..n..(sample[1] and (" ["..sample[1].."]") or " [empty/unknown]"))
 end
 print("Choose inventory number, Enter keeps, 0 clears.")
 for _,r in ipairs(roles) do
  while true do
   write(names[r].." ["..(cfg.bindings[r] or "none").."]: ")
   local input=read(); if input=="" then break end
   local i=tonumber(input)
   if i==0 then cfg.bindings[r]=nil; break end
   if i and inv[i] then cfg.bindings[r]=inv[i]; break end
   print("Invalid selection")
  end
 end
 save()
end
if args[1]=="setup" or not fs.exists(PATH) then setup() end
local opened=false
for _,n in ipairs(peripheral.getNames()) do
 if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then rednet.open(n); opened=true end
end
assert(opened,"Wireless modem required on controller (in addition to inventory network)")
local stocks,workers={},{}
local auto,autoNotice,dispatch,nextAt=false,"Auto off",nil,0
local serial=0
local copyPending
local rebootRequested=false
local function sendWorker(id,action)
 serial=serial+1
 local request="bone:"..os.getComputerID()..":"..os.epoch("utc")..":"..serial
 rednet.send(id,{v=1,kind="command",farm=cfg.farm,action=action,request=request},PROTO)
 return request
end
local function setAuto(action)
 if action=="auto_start" then
  if cfg.lock or dispatch or copyPending then return false,"Finish current job first" end
  auto=true; autoNotice="Waiting for ready turtles"; nextAt=0; return true,autoNotice
 elseif action=="auto_off" then auto=false; autoNotice="Auto off - current job finishes"; return true,autoNotice
 elseif action=="stop_all" then
  auto=false; autoNotice="Stop requested"; dispatch=nil
  for id in pairs(workers) do sendWorker(id,"stop") end
  return true,autoNotice
 end
 return false,"Unknown action"
end
local function now() return os.epoch("utc") end
local function rotate(x,z,delta)
 for _=1,delta do x,z=z,-x end
 return x,z
end
local function copyMap()
 local main,helper,hid
 if auto or dispatch or cfg.lock or copyPending then return nil,nil,"Auto off; finish jobs first" end
 for id,w in pairs(workers) do
  local d=w.data
  if now()-w.seen>6500 or d.version~=VERSION or not d.atHome or not d.trusted or d.busy or d.lease or d.sourceRepair then return nil,nil,"Both turtles must be home" end
  if d.workerRole=="main" then if main then return nil,nil,"One MAIN required" end; main=d
  elseif d.workerRole=="helper" then if helper then return nil,nil,"One HELPER required" end; helper=d; hid=id end
 end
 if not main or not helper then return nil,nil,"MAIN and HELPER required" end
 local a=main.points and main.points.neutral
 local b=helper.points and helper.points.neutral
 if not a or not b then return nil,nil,"Teach same neutral pose on both" end
 local delta=(b.h-a.h)%4
 local map={}
 for _,r in ipairs(roles) do
  local p=main.points[r]
  if not p then return nil,nil,"Teach MAIN "..r end
  local x,z=rotate(p.x-a.x,p.z-a.z,delta)
  map[r]={x=b.x+x,y=b.y+p.y-a.y,z=b.z+z,h=(p.h+delta)%4,side=p.side,block=p.block}
 end
 return hid,map
end
local function scan()
 local nextStock={}
 for _,role in ipairs(roles) do
  local n=cfg.bindings[role]
  local stock={peripheral=n,ready=false,count=0,total=0,used=0,contents={}}
  if n then
   local ok,list=pcall(peripheral.call,n,"list")
   local sok,size=pcall(peripheral.call,n,"size")
   if ok and type(list)=="table" and sok and type(size)=="number" then
    stock.ready=true; stock.slots=size
    for _,item in pairs(list) do
     if type(item)=="table" and type(item.count)=="number" then
      stock.used=stock.used+1; stock.total=stock.total+item.count
      if type(item.name)=="string" then stock.contents[item.name]=(stock.contents[item.name] or 0)+item.count end
      if not filters[role] or filters[role][item.name] then stock.count=stock.count+item.count end
     end
    end
   end
  end
  nextStock[role]=stock
 end
 stocks=nextStock
end
-- Use the common neutral pose if taught; otherwise the shared output
-- access pose is the reference. Farmers must teach that pose identically.
local function validatePlots(main,helper)
 local m,h=main.points,helper.points
 if type(m)~="table" or type(h)~="table" then return false,"Teach both plots" end
 local ma,ha=m.neutral,h.neutral
 if not ma or not ha then ma,ha=m.output,h.output; if not ma or not ha or ma.side~=ha.side then return false,"Teach common neutral pose" end end
 local function valid(p)
  return type(p)=="table" and type(p.x)=="number" and type(p.y)=="number" and type(p.z)=="number" and type(p.h)=="number"
 end
 for _,p in ipairs({ma,ha,m.corner1,m.corner2,h.corner1,h.corner2}) do if not valid(p) then return false,"Teach shared output and corners" end end
 if not valid(m.corner1) or not valid(m.corner2) or not valid(h.corner1) or not valid(h.corner2) then return false,"Teach both plot corners" end
 local delta=(ma.h-ha.h)%4
 local function convert(p)
  local x,z=rotate(p.x-ha.x,p.z-ha.z,delta)
  return {x=ma.x+x,y=ma.y+p.y-ha.y,z=ma.z+z}
 end
 local a,b=m.corner1,m.corner2
 local c,d=convert(h.corner1),convert(h.corner2)
 if a.y~=b.y or c.y~=d.y or a.y~=c.y then return false,"Plot travel heights differ" end
 if math.max(math.min(a.x,b.x),math.min(c.x,d.x))<=math.min(math.max(a.x,b.x),math.max(c.x,d.x)) and
    math.max(math.min(a.z,b.z),math.min(c.z,d.z))<=math.min(math.max(a.z,b.z),math.max(c.z,d.z)) then return false,"Plot rectangles overlap" end
 return true
end
local function workerReady(w)
 local d=w.data
 if now()-w.seen>6500 or d.version~=VERSION or not d.atHome or d.busy or d.recording or d.lease or d.sourceRepair then return false,"Waiting for both at home" end
 if not d.points then return false,"Teach turtle points" end
 for _,r in ipairs({"stone","coal","output","corner1","corner2"}) do if not d.points[r] then return false,"Teach "..r.." on "..d.name end end
 if d.workerRole=="main" and (not d.points.bone or not d.points.source_top) then return false,"Teach MAIN bone/source_top" end
 return true
end
local function startWorker(id)
 return {id=id,request=sendWorker(id,"cycle"),at=now()}
end
local function stopBatch(why)
 auto=false; autoNotice=why
 for _,d in pairs(dispatch or {}) do sendWorker(d.id,"stop") end
 dispatch=nil
end
local function observe(d)
 local w=workers[d.id]
 if not w or now()-w.seen>6500 then return false,"Worker link lost" end
 if w.data.busy then d.seenBusy=true end
 if d.rejected then return false,d.rejected end
 if d.seenBusy and not w.data.busy and w.data.phase=="Fault" then return false,w.data.lastResult or "Worker fault" end
 if not d.seenBusy and now()-d.at>12000 then return false,"Cycle did not start" end
 d.done=d.seenBusy and not w.data.busy and w.data.phase=="Done" and w.data.atHome
 return true
end
local function autoTick()
 if dispatch then
  local m=dispatch.main
  local ok,why=observe(m)
  if not ok then stopBatch(why); return end
  local main=workers[m.id].data
  if dispatch.helper then
   local hok,hwhy=observe(dispatch.helper)
   if not hok then stopBatch(hwhy); return end
   if m.done and dispatch.helper.done and not cfg.lock then
    dispatch=nil; nextAt=now()+5000; autoNotice=auto and "Both done; next in 5s" or "Auto off"
   else autoNotice="MAIN: "..(main.phase or "?").." | HELPER: "..(workers[dispatch.helper.id].data.phase or "?") end
  elseif auto and ((main.plotSafe and main.busy) or m.done) then
   local helperId
   for id,w in pairs(workers) do if w.data.workerRole=="helper" then helperId=id end end
   local ready,msg=false,"Waiting for HELPER"
   if helperId then ready,msg=workerReady(workers[helperId]) end
   if ready then dispatch.helper=startWorker(helperId); autoNotice="HELPER starting; MAIN harvesting"
   else autoNotice=msg or "Waiting for HELPER" end
  elseif not auto and m.done and not cfg.lock then dispatch=nil; autoNotice="Auto off"
  else autoNotice="MAIN: "..(main.phase or "?") end
  return
 end
 if not auto or cfg.lock or copyPending or now()<nextAt then return end
 local assigned={}
 for id,w in pairs(workers) do
  local d=w.data
  local ready,msg=workerReady(w)
  if not ready then autoNotice=msg; return end
  if d.workerRole~="main" and d.workerRole~="helper" then autoNotice="Assign MAIN and HELPER"; return end
  if assigned[d.workerRole] then autoNotice="Need one MAIN and one HELPER"; return end
  assigned[d.workerRole]=id
 end
 if not assigned.main or not assigned.helper then autoNotice="Waiting for MAIN and HELPER"; return end
 local safe,msg=validatePlots(workers[assigned.main].data,workers[assigned.helper].data)
 if not safe then autoNotice=msg; return end
 dispatch={main=startWorker(assigned.main)}; autoNotice="MAIN growing"
end
local function canReboot()
 if auto or dispatch or copyPending or cfg.lock then return false,"Auto off; finish jobs first" end
 local roles={}
 for _,w in pairs(workers) do
  local d=w.data
  if now()-w.seen>6500 or not d.trusted or not d.atHome or d.busy or d.lease or d.sourceRepair or d.recording then return false,"Both turtles must be home" end
  roles[d.workerRole or "?"]=true
 end
 if not roles.main or not roles.helper then return false,"Waiting for MAIN and HELPER" end
 return true,"Rebooting controller"
end
local function status()
 return {v=1,kind="controller",version=VERSION,release=RELEASE,rebootSupported=true,farm=cfg.farm,stocks=stocks,lock=cfg.lock,auto=auto,autoNotice=autoNotice}
end
local function service()
 scan()
 rednet.broadcast(status(),PROTO)
 rednet.broadcast({v=1,kind="discover",farm=cfg.farm},PROTO)
 local t=os.startTimer(2)
 while true do
  local e,a,b,c=os.pullEvent()
  if e=="timer" and a==t then
   scan()
   if copyPending and now()-copyPending.at>8000 then
    rednet.send(copyPending.sender,{v=1,kind="ack",farm=cfg.farm,request=copyPending.clientRequest,ok=false,message="Copy timed out; check helper"},PROTO)
    copyPending=nil
   end
   autoTick(); rednet.broadcast(status(),PROTO)
   rednet.broadcast({v=1,kind="discover",farm=cfg.farm},PROTO)
   t=os.startTimer(2)
  elseif e=="rednet_message" and c==PROTO and type(b)=="table" and b.v==1 then
   if b.kind=="worker" and b.farm==cfg.farm and type(b.name)=="string" then
    workers[a]={data=b,seen=now()}
    if dispatch then for _,d in pairs(dispatch) do if d.id==a and b.busy then d.seenBusy=true end end end
   elseif b.kind=="discover" and (not b.farm or b.farm==cfg.farm) then rednet.send(a,status(),PROTO)
   elseif b.kind=="farm_command" and b.farm==cfg.farm then
    if b.action=="reboot" then
     local ok,msg=canReboot()
     if ok then save(); rebootRequested=true end
     rednet.send(a,{v=1,kind="ack",farm=cfg.farm,request=b.request,ok=ok,message=msg},PROTO)
     if ok then return end
    elseif b.action=="copy_chests" then
     local id,map,why=copyMap()
     if not id then rednet.send(a,{v=1,kind="ack",farm=cfg.farm,request=b.request,ok=false,message=why},PROTO)
     else
      serial=serial+1
      local req="copy:"..os.getComputerID()..":"..now()..":"..serial
      copyPending={id=id,request=req,sender=a,clientRequest=b.request,at=now()}
      rednet.send(id,{v=1,kind="command",farm=cfg.farm,action="copy_chests",role=map,request=req},PROTO)
     end
    else
     local ok,msg=setAuto(b.action)
     rednet.send(a,{v=1,kind="ack",farm=cfg.farm,request=b.request,ok=ok,message=msg},PROTO)
    end
    rednet.broadcast(status(),PROTO)
   elseif b.kind=="ack" and copyPending and a==copyPending.id and b.request==copyPending.request and b.farm==cfg.farm then
    rednet.send(copyPending.sender,{v=1,kind="ack",farm=cfg.farm,request=copyPending.clientRequest,ok=b.ok,message=b.message},PROTO)
    autoNotice=b.ok and "MAIN chest map copied" or tostring(b.message); copyPending=nil
   elseif b.kind=="ack" and dispatch and b.farm==cfg.farm then
    for _,d in pairs(dispatch) do if a==d.id and b.request==d.request and not b.ok then d.rejected=b.message or "Cycle rejected"; autoNotice=d.rejected end end
   elseif b.kind=="lock_request" and b.farm==cfg.farm and type(b.token)=="string" and #b.token<100 then
    local ok,reason,retry=false,"Airspace busy",true
    if cfg.lock and cfg.lock.owner==a and cfg.lock.token==b.token then ok=true
    elseif not cfg.lock and not copyPending then
     local w=workers[a]
     if not w or now()-w.seen>6500 or w.data.version~=VERSION or not w.data.trusted or w.data.sourceRepair then reason="Worker position not confirmed"; retry=false
     elseif not w.data.atHome and not w.data.plotSafe and b.purpose~="return" then reason="Worker position not confirmed"
     else
      ok=true
      for id,other in pairs(workers) do
       if id~=a then
        local od=other.data
        if od.version~=VERSION or now()-other.seen>6500 or not (od.atHome or od.plotSafe) then ok=false; reason="Other turtle not in safe zone"; break end
        -- Never regrow while the other turtle is still in its plot.
        if w.data.workerRole=="main" and b.purpose=="cycle" and not od.atHome then ok=false; reason="Waiting for HELPER home"; break end
        if od.plotSafe then
         local md,hd=w.data,od
         if md.workerRole~="main" then md,hd=od,w.data end
         local valid,why=validatePlots(md,hd)
         if not valid then ok=false; reason=why; retry=false; break end
        end
       end
      end
      if ok then cfg.lock={owner=a,token=b.token}; save() end
     end
    end
    rednet.send(a,{v=1,kind="lock_reply",farm=cfg.farm,token=b.token,ok=ok,message=reason,retry=retry},PROTO)
    rednet.broadcast(status(),PROTO)
   elseif b.kind=="release" and b.farm==cfg.farm and type(b.token)=="string" then
    if cfg.lock and cfg.lock.owner==a and cfg.lock.token==b.token then cfg.lock=nil; save() end
    if not cfg.lock or cfg.lock.owner~=a or cfg.lock.token~=b.token then
     rednet.send(a,{v=1,kind="released",farm=cfg.farm,token=b.token},PROTO)
    end
    rednet.broadcast(status(),PROTO)
   end
  end
 end
end
local function draw()
 local w,h=term.getSize()
 term.setBackgroundColor(colors.black); term.clear()
 local function line(y,s,fg,bg)
  if y>h then return end
  term.setCursorPos(1,y); term.setTextColor(fg or colors.white); term.setBackgroundColor(bg or colors.black)
  term.write((s..string.rep(" ",w)):sub(1,w))
 end
 line(1," TGt | BONE "..cfg.farm.."  PHASE 2",colors.white,colors.red)
 line(3,"INVENTORIES",colors.white,colors.blue)
 for i,r in ipairs(roles) do
  local s=stocks[r]
  local info=s and s.ready and (s.count.." items | "..s.used.."/"..s.slots.." slots") or (cfg.bindings[r] and "OFFLINE" or "Unmapped")
  line(3+i,names[r]..": "..info,s and s.ready and colors.lime or colors.orange)
 end
 line(8,cfg.lock and ("Airspace: #"..cfg.lock.owner) or "Airspace: clear",cfg.lock and colors.orange or colors.lime)
 line(9,"TURTLES",colors.white,colors.blue)
 local ids={}; for id,n in pairs(workers) do if n.data.farm==cfg.farm then ids[#ids+1]=id end end; table.sort(ids)
 for i,id in ipairs(ids) do
  local n=workers[id]; local d=n.data
  line(9+i,d.name.." #"..id.." "..(d.workerRole or "unset").." | "..(now()-n.seen<6500 and ("Fuel "..tostring(d.fuel).." | "..(d.trusted and (d.phase or "Ready") or "Rehome")) or "OFFLINE"),now()-n.seen<6500 and colors.lime or colors.orange)
 end
 if #ids==0 then line(10,"Waiting for workers...",colors.lightGray) end
 line(h-4,(auto and "AUTO ON | " or "AUTO OFF | ")..autoNotice,auto and colors.lime or colors.yellow)
 line(h-3,"A: auto toggle   X: STOP ALL")
 line(h-2,"C: inventory config  T: turtle remote")
 line(h-1,"Q: quit | U: clear stuck lock",colors.lightGray)
end
local function ui()
 local t=os.startTimer(1)
 while true do
  draw()
  local e,a,b=os.pullEvent()
  if e=="timer" and a==t then t=os.startTimer(1)
  elseif e=="key" and not b then
   if a==keys.q then setAuto("auto_off"); return
   elseif a==keys.a then setAuto(auto and "auto_off" or "auto_start")
   elseif a==keys.x then setAuto("stop_all")
   elseif a==keys.c then if auto or dispatch then print("Disable auto and wait for cycle"); sleep(2) else setup(); if not cfg.lock then workers={}; scan() end end
   elseif a==keys.u and cfg.lock then
    local owner=cfg.lock.owner
    local token=cfg.lock.token
    term.clear(); term.setCursorPos(1,1)
    print("Only unlock when BOTH turtles are stopped at home.")
    print("Type UNLOCK to confirm.")
    if read()=="UNLOCK" and cfg.lock and cfg.lock.owner==owner and cfg.lock.token==token then
     local w=workers[owner]
     if w and now()-w.seen<6500 and (w.data.busy or w.data.sourceRepair) then print("Owner busy/source repair; refused"); sleep(2)
     else cfg.lock=nil; save(); rednet.broadcast(status(),PROTO) end
    end
   elseif a==keys.t then
    if shell.resolveProgram("bonepocket") then shell.run("bonepocket",cfg.farm)
    else print("Install: tgt install bonepocket"); sleep(2) end
   end
  end
 end
end
parallel.waitForAny(service,ui)
if rebootRequested then sleep(0.25); os.reboot() end
term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear(); term.setCursorPos(1,1)
