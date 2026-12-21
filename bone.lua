-- TGt CraftOS bone controller v0.1.0
local VERSION,PROTO,PATH="0.1.0","tgt.bone.v1",".bone.cfg"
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
local function now() return os.epoch("utc") end
local function scan()
 local nextStock={}
 for _,role in ipairs(roles) do
  local n=cfg.bindings[role]
  local stock={peripheral=n,ready=false,count=0,total=0,used=0}
  if n then
   local ok,list=pcall(peripheral.call,n,"list")
   local sok,size=pcall(peripheral.call,n,"size")
   if ok and type(list)=="table" and sok and type(size)=="number" then
    stock.ready=true; stock.slots=size
    for _,item in pairs(list) do
     if type(item)=="table" and type(item.count)=="number" then
      stock.used=stock.used+1; stock.total=stock.total+item.count
      if not filters[role] or filters[role][item.name] then stock.count=stock.count+item.count end
     end
    end
   end
  end
  nextStock[role]=stock
 end
 stocks=nextStock
end
local function status()
 return {v=1,kind="controller",version=VERSION,farm=cfg.farm,stocks=stocks}
end
local function service()
 scan()
 rednet.broadcast(status(),PROTO)
 rednet.broadcast({v=1,kind="discover",farm=cfg.farm},PROTO)
 local t=os.startTimer(2)
 while true do
  local e,a,b,c=os.pullEvent()
  if e=="timer" and a==t then
   scan(); rednet.broadcast(status(),PROTO)
   rednet.broadcast({v=1,kind="discover",farm=cfg.farm},PROTO)
   t=os.startTimer(2)
  elseif e=="rednet_message" and c==PROTO and type(b)=="table" and b.v==1 then
   if b.kind=="worker" and b.farm==cfg.farm and type(b.name)=="string" then workers[a]={data=b,seen=now()}
   elseif b.kind=="discover" and (not b.farm or b.farm==cfg.farm) then rednet.send(a,status(),PROTO) end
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
 line(1," TGt | BONE "..cfg.farm.."  PHASE 1",colors.white,colors.red)
 line(3,"INVENTORIES",colors.white,colors.blue)
 for i,r in ipairs(roles) do
  local s=stocks[r]
  local info=s and s.ready and (s.count.." items | "..s.used.."/"..s.slots.." slots") or (cfg.bindings[r] and "OFFLINE" or "Unmapped")
  line(3+i,names[r]..": "..info,s and s.ready and colors.lime or colors.orange)
 end
 line(9,"TURTLES",colors.white,colors.blue)
 local ids={}; for id,n in pairs(workers) do if n.data.farm==cfg.farm then ids[#ids+1]=id end end; table.sort(ids)
 for i,id in ipairs(ids) do
  local n=workers[id]; local d=n.data
  line(9+i,d.name.." #"..id.." | "..(now()-n.seen<6500 and ("Fuel "..tostring(d.fuel).." | "..(d.trusted and "Ready" or "Rehome")) or "OFFLINE"),now()-n.seen<6500 and colors.lime or colors.orange)
 end
 if #ids==0 then line(10,"Waiting for workers...",colors.lightGray) end
 line(h-2,"C: inventory config  T: turtle remote")
 line(h-1,"Q: quit  |  No harvesting enabled",colors.lightGray)
end
local function ui()
 local t=os.startTimer(1)
 while true do
  draw()
  local e,a,b=os.pullEvent()
  if e=="timer" and a==t then t=os.startTimer(1)
  elseif e=="key" and not b then
   if a==keys.q then return
   elseif a==keys.c then setup(); workers={}; scan()
   elseif a==keys.t then
    if shell.resolveProgram("bonepocket") then shell.run("bonepocket",cfg.farm)
    else print("Install: tgt install bonepocket"); sleep(2) end
   end
  end
 end
end
parallel.waitForAny(service,ui)
term.setBackgroundColor(colors.black); term.setTextColor(colors.white); term.clear(); term.setCursorPos(1,1)
