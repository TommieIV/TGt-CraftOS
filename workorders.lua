-- TGt CraftOS Work Orders v0.1.0: live material registry and manual dispatch.
local VERSION,PATH="0.1.0",".workorders.cfg"
local P1,P2,P3="tgt.craftos.v1","tgt.bone.v1","tgt.material.v1"
local opened=false
for _,n in ipairs(peripheral.getNames()) do
 if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then rednet.open(n); opened=true end
end
assert(opened,"Wireless modem required")
local function readConfig()
 for _,p in ipairs({PATH,PATH..".bak"}) do
  local f=fs.open(p,"r")
  if f then local d=textutils.unserialize(f.readAll()); f.close(); if type(d)=="table" and type(d.orders)=="table" and type(d.thresholds)=="table" then return d end end
 end
 return {orders={},thresholds={},nextID=1}
end
local cfg=readConfig()
local function save()
 local f=assert(fs.open(PATH..".tmp","w"));f.write(textutils.serialize(cfg));f.close()
 if fs.exists(PATH) then
  if fs.exists(PATH..".bak") then fs.delete(PATH..".bak") end
  fs.move(PATH,PATH..".bak")
 end
 fs.move(PATH..".tmp",PATH)
end
local function now() return os.epoch("utc") end
local function name(id)
 return (id:gsub("^minecraft:",""):gsub("^tgt:",""):gsub("_"," "))
end
local machines={}
local function online(m) return m and now()-m.seen<8000 end
local function intake(rows,id,role,count,low,target,label)
 if type(id)~="string" or type(count)~="number" or count<0 then return end
 rows[#rows+1]={id=id,role=role,count=math.floor(count),low=math.max(0,math.floor(tonumber(low) or 0)),target=math.max(0,math.floor(tonumber(target) or 0)),label=label or name(id)}
end
local compost={["minecraft:moss_block"]=true,["minecraft:moss_carpet"]=true,["minecraft:azalea"]=true,["minecraft:flowering_azalea"]=true,["minecraft:wheat_seeds"]=true,["minecraft:short_grass"]=true,["minecraft:grass"]=true,["minecraft:tall_grass"]=true}
local function normalize(sender,p,d)
 local rows,mname,device={},nil,nil
 if p==P1 and d.kind=="status" then
  mname=d.node;device=d.device
  if device=="tree" then
   local s,c=d.supplies or {},d.calibration or {}
   if s.ready then
    local low=tonumber(c.sapLow) or 16
    intake(rows,"minecraft:birch_sapling","in",s.sap,low,math.max(64,low*2,tonumber(c.reserve) or 0))
    low=d.growth=="bone" and (tonumber(c.boneLow) or 32) or 0
    intake(rows,"minecraft:bone_meal","in",s.bone,low,math.max(128,low*2))
    for id,count in pairs(s.contents or {}) do intake(rows,id,"out",count) end
   end
  elseif device=="stone" then
   if d.stock and d.stock.ok then intake(rows,"minecraft:cobblestone","out",d.stock.count) end
  elseif device~="power" then return end
 elseif p==P2 and d.kind=="controller" then
  mname=d.farm;device="bone";local stocks=d.stocks or {}
  for _,r in ipairs({{"stone","minecraft:stone",64,256},{"coal","minecraft:coal",16,64},{"bone","minecraft:bone_meal",8,32}}) do
   local s=stocks[r[1]]
   if s and s.ready then
    -- Coalition includes charcoal; show distinct stock so coal orders do not overstate availability.
    if r[1]=="coal" and s.contents then
     local coal=s.contents["minecraft:coal"] or 0
     local char=s.contents["minecraft:charcoal"] or 0
     intake(rows,"minecraft:coal","in",coal+char,r[3],r[4],"Coal / charcoal")
    else intake(rows,r[2],"in",s.count,r[3],r[4]) end
   end
  end
  local s=stocks.output
  if s and s.ready then
   if s.contents then
    local total=0
    for id,count in pairs(s.contents) do if compost[id] then total=total+count end;intake(rows,id,"out",count) end
    intake(rows,"tgt:compostables","out",total,0,0,"Mixed compostables")
   else intake(rows,"tgt:compostables","out",s.count,0,0,"Harvest (mixed)") end
  end
 elseif p==P3 and d.kind=="materials" then
  mname=d.node;device=d.device or "storage"
  for _,r in ipairs(d.materials or {}) do
   if type(r)=="table" and (r.role=="in" or r.role=="out") then intake(rows,r.id,r.role,r.count,r.low,r.target,r.label) end
  end
 else return end
 if type(mname)~="string" then return end
 table.sort(rows,function(a,b) if a.role~=b.role then return a.role<b.role end;return a.id<b.id end)
 local key=p..":"..sender
 machines[key]={key=key,name=mname,device=device,rows=rows,seen=now()}
end
local function threshold(m,r)
 local t=cfg.thresholds[m.key.."|"..r.role.."|"..r.id]
 if t then return t.low,t.target end
 return r.low,math.max(r.target,r.low)
end
local function active(o) return o.state=="OPEN" or o.state=="PICKED" end
local function reserve(key,id)
 local n=0;for _,o in ipairs(cfg.orders) do if o.state=="OPEN" and o.from==key and (o.item==id or (id=="tgt:compostables" and compost[o.item]) or (o.item=="tgt:compostables" and compost[id])) then n=n+o.amount end end;return n
end
local function already(key,id)
 for _,o in ipairs(cfg.orders) do if active(o) and o.to==key and (o.demandItem or o.item)==id then return true end end
 return false
end
local function suggestions()
 local result={}
 for key,m in pairs(machines) do if online(m) then
  for _,r in ipairs(m.rows) do if r.role=="in" then
   local low,target=threshold(m,r)
   if low>0 and r.count<low and not already(key,r.id) then
    local best,bestCount,bestItem=nil,0,nil
    for sid,s in pairs(machines) do if sid~=key and online(s) then
     for _,out in ipairs(s.rows) do if out.role=="out" and (out.id==r.id or (m.device=="bone" and r.id=="minecraft:coal" and out.id=="minecraft:charcoal")) then
      local available=math.max(0,out.count-reserve(sid,out.id))
      if available>bestCount then best,bestCount,bestItem=s,available,out.id end
     end end
    end end
    local amount=math.max(1,target-r.count)
    if best then amount=math.min(amount,bestCount) end
    result[#result+1]={to=key,toName=m.name,from=best and best.key or "manual",fromName=best and best.name or "Unassigned",item=bestItem or r.id,demandItem=r.id,label=bestItem and name(bestItem) or r.label,amount=amount,stock=r.count,low=low}
   end
  end end
 end end
 table.sort(result,function(a,b) if (a.from=="manual")~=(b.from=="manual") then return a.from~="manual" end;if a.toName~=b.toName then return a.toName<b.toName end;return a.item<b.item end)
 return result
end
local function create(o)
 local id=cfg.nextID or 1;cfg.nextID=id+1
 cfg.orders[#cfg.orders+1]={id=id,from=o.from,fromName=o.fromName,to=o.to,toName=o.toName,item=o.item,demandItem=o.demandItem,label=o.label,amount=o.amount,state="OPEN",created=now()}
 save();return id
end
local function machineList()
 local a={};for _,m in pairs(machines) do a[#a+1]=m end;table.sort(a,function(x,y) return x.name<y.name end);return a
end
local page="stock"
local history=false
local machineIndex,rowIndex,sugIndex,orderIndex=1,1,1,1
local notice="Discovering machines..."
local hits={}
local function current()
 local a=machineList();machineIndex=math.max(1,math.min(machineIndex,#a))
 return a[machineIndex],#a
end
local function rowsCurrent()
 local m=current()
 if not m then return end
 rowIndex=math.max(1,math.min(rowIndex,#m.rows))
 return m,m.rows[rowIndex]
end
local function labelAmount(n) return tostring(n) end
local function promptLine(label,default)
 write(label.." ["..tostring(default).."]: ");local v=read();return v~="" and v or tostring(default)
end
local function editThreshold()
 local m,r=rowsCurrent()
 if not r or r.role~="in" then notice="Select an input material";return end
 term.clear();term.setCursorPos(1,1);print(m.name.." / "..r.label)
 local low,target=threshold(m,r)
 local n=tonumber(promptLine("Low items (0=off)",low));local t=tonumber(promptLine("Target items",target))
 if not n or not t or n<0 or t<n or n~=math.floor(n) or t~=math.floor(t) or t>1000000 then notice="Invalid levels";return end
 cfg.thresholds[m.key.."|"..r.role.."|"..r.id]={low=n,target=t};save();notice="Threshold saved"
end
local function manualOrder()
 local m,r=rowsCurrent()
 if not m or not r or r.role~="out" or not online(m) then notice="Select online output";return end
 local available=r.count-reserve(m.key,r.id);if available<1 then notice="No available stock";return end
 term.clear();term.setCursorPos(1,1);print("Transport "..r.label.." from "..m.name)
 local dests={}
 for _,d in ipairs(machineList()) do if d.key~=m.key then dests[#dests+1]=d;print(#dests..": "..d.name) end end
 write("Destination # or name: ");local d=read();if d=="" then notice="Cancelled";return end
 local target=dests[tonumber(d) or -1]
 local to=target and target.key or ("manual:"..d:sub(1,40))
 local toName=target and target.name or d:sub(1,40)
 local amount=tonumber(promptLine("Items",math.min(64,available)))
 if not amount or amount<1 or amount>available or amount~=math.floor(amount) then notice="Invalid quantity";return end
 local id=create({from=m.key,fromName=m.name,to=to,toName=toName,item=r.id,label=r.label,amount=amount});notice="Created order #"..id;page="orders";history=false;orderIndex=1
end
local function chooseSuggestion()
 local a=suggestions();local s=a[sugIndex];if not s then notice="No suggestion";return end
 if s.from=="manual" then
  term.clear();term.setCursorPos(1,1);print("No live supplier for "..s.label)
  s.fromName=promptLine("Pickup location","External stock")
 end
 local id=create(s);notice="Created order #"..id;page="orders";history=false;orderIndex=1
end
local function orderList()
 local a={};for i=#cfg.orders,1,-1 do if history or active(cfg.orders[i]) then a[#a+1]=cfg.orders[i] end end;return a
end
local function updateOrder(state)
 local a=orderList();local o=a[orderIndex];if not o or not active(o) then return end
 if state=="PICKED" and o.state~="OPEN" then return end
 if state=="DELIVERED" and o.state~="PICKED" then notice="Mark picked up first";return end
 o.state=state;o.updated=now();save();notice="Order #"..o.id.." "..state;orderIndex=math.max(1,math.min(orderIndex,#orderList()))
end
local function discover()
 rednet.broadcast({v=1,kind="discover"},P1);rednet.broadcast({v=1,kind="discover"},P2);rednet.broadcast({v=1,kind="discover"},P3)
end
local function draw()
 local w,h=term.getSize();hits={}
 term.setBackgroundColor(colors.black);term.clear()
 local function put(x,y,width,s,fg,bg)
  if y<1 or y>h or width<1 then return end
  term.setCursorPos(x,y);term.setTextColor(fg or colors.white);term.setBackgroundColor(bg or colors.black);term.write((tostring(s)..string.rep(" ",width)):sub(1,width))
 end
 local function btn(x,y,width,s,fn,bg) put(x,y,width,s,colors.white,bg or colors.gray);hits[#hits+1]={x=x,y=y,w=width,fn=fn} end
 local half=math.floor(w/2);local third=math.floor(w/3)
 put(1,1,w," TGt | WORK ORDERS "..VERSION,colors.white,colors.red)
 btn(1,2,third,"STOCK",function()page="stock"end,page=="stock" and colors.blue or colors.gray)
 btn(third+1,2,third,"LOW",function()page="low"end,page=="low" and colors.blue or colors.gray)
 btn(2*third+1,2,w-2*third,"JOBS",function()page="orders"end,page=="orders" and colors.blue or colors.gray)
 if page=="stock" then
  local m,n=current()
  if m then
   btn(1,3,w," "..m.name.." ("..machineIndex.."/"..n..") >",function()machineIndex=machineIndex%n+1;rowIndex=1 end,online(m) and colors.green or colors.red)
   put(1,4,w,online(m) and " Live | items" or " OFFLINE - last reading",online(m) and colors.lime or colors.orange)
   local count=math.max(1,h-10);local visible=math.max(0,rowIndex-count)
   rowIndex=math.max(1,math.min(rowIndex,#m.rows))
   for i=1,count do local j=i+visible;local r=m.rows[j];if r then
    local low=threshold(m,r);local warn=r.role=="in" and low>0 and r.count<low
    btn(1,4+i,w,(r.role=="in" and "I " or "O ")..r.label.." "..r.count,function()rowIndex=j end,rowIndex==j and colors.blue or warn and colors.orange or colors.gray)
   end end
   if #m.rows==0 then put(1,6,w," No item data reported",colors.lightGray) end
   btn(1,h-5,half," ^ ROW",function()rowIndex=math.max(1,rowIndex-1)end)
   btn(half+1,h-5,w-half," v ROW",function()rowIndex=math.min(#m.rows,rowIndex+1)end)
   btn(1,h-4,half," SET LOW",editThreshold,colors.blue)
   btn(half+1,h-4,w-half," NEW JOB",manualOrder,colors.green)
  else put(1,5,w," Waiting for machines...") end
 elseif page=="low" then
  local a=suggestions();sugIndex=math.max(1,math.min(sugIndex,#a));local s=a[sugIndex]
  put(1,3,w," "..#a.." low-stock suggestions",colors.lightGray)
  if s then
   btn(1,4,w," Suggestion "..sugIndex.."/"..#a.." >",function()sugIndex=sugIndex%#a+1 end,colors.blue)
   put(1,6,w," "..s.label,colors.white,colors.gray)
   put(1,7,w," Qty: "..s.amount.." items")
   put(1,9,w," From: "..s.fromName)
   put(1,10,w," To: "..s.toName)
   put(1,12,w," Stock "..s.stock.." / low "..s.low,colors.orange)
   btn(1,h-4,w," CREATE TRANSPORT",chooseSuggestion,colors.green)
  else put(1,6,w," No low-stock jobs needed",colors.lime) end
 else
  local a=orderList();orderIndex=math.max(1,math.min(orderIndex,#a));local o=a[orderIndex]
  btn(1,3,w,history and " HISTORY | show active >" or (" "..#a.." active | history >"),function()history=not history;orderIndex=1 end,colors.gray)
  if o then
   btn(1,4,w," #"..o.id.." "..o.state.." ("..orderIndex.."/"..#a..") >",function()orderIndex=orderIndex%#a+1 end,colors.blue)
   put(1,6,w," "..o.label,colors.white,colors.gray)
   put(1,7,w," Qty: "..o.amount.." items")
   put(1,9,w," From: "..o.fromName)
   put(1,10,w," To: "..o.toName)
   if active(o) then
   btn(1,h-6,w,o.state=="OPEN" and " MARK PICKED UP" or " MARK DELIVERED",function()updateOrder(o.state=="OPEN" and "PICKED" or "DELIVERED")end,colors.green)
   btn(1,h-4,w," CANCEL ORDER",function()updateOrder("CANCELLED")end,colors.red)
   end
  else put(1,6,w," No active transport jobs",colors.lime) end
 end
 put(1,h-2,w,notice,colors.yellow)
 btn(1,h,w," < BACK (Q)",function()page="exit"end,colors.gray)
end
discover();local timer=os.startTimer(2)
while page~="exit" do
 draw()
 local e,a,b,c=os.pullEvent()
 if e=="timer" and a==timer then discover();timer=os.startTimer(2)
 elseif e=="rednet_message" and type(b)=="table" and b.v==1 then normalize(a,c,b)
 elseif e=="mouse_click" and a==1 then for _,hit in ipairs(hits) do if c==hit.y and b>=hit.x and b<hit.x+hit.w then hit.fn();break end end
 elseif e=="key" and not b then
  if a==keys.q then page="exit"
  elseif a==keys.tab then page=({stock="low",low="orders",orders="stock"})[page]
  elseif a==keys.up then if page=="stock" then rowIndex=math.max(1,rowIndex-1) elseif page=="low" then sugIndex=math.max(1,sugIndex-1) else orderIndex=math.max(1,orderIndex-1) end
  elseif a==keys.down then if page=="stock" then rowIndex=rowIndex+1 elseif page=="low" then sugIndex=sugIndex+1 else orderIndex=orderIndex+1 end
  elseif a==keys.n and page=="stock" then local _,n=current();if n>0 then machineIndex=machineIndex%n+1;rowIndex=1 end
  elseif a==keys.enter and page=="low" then chooseSuggestion()
  end
 end
end
term.setBackgroundColor(colors.black);term.setTextColor(colors.white);term.clear();term.setCursorPos(1,1)
