-- TGt CraftOS Pocket v0.3
local protocol="tgt.craftos.v1"
local opened=false
for _,n in ipairs(peripheral.getNames()) do
 if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then rednet.open(n); opened=true end
end
if not opened then error("Wireless modem required") end
local nodes,ids={},{}
local index,page,request=1,1,0
local notice="Discovering..."
local pending
local actions={{"START AUTO","start"},{"STOP ALL","stop"},{"Extend saw","extend"},{"Retract saw","retract"},{"Full cut cycle","cut"},{"Plant sapling","plant"},{"Bone pulse","bone"},{"Bone repeat","bone_repeat"},{"Toggle growth","growth_toggle"}}
local selected=1
local stockOffset=0
local function now() return os.epoch("utc")/1000 end
local function current() return nodes[ids[index]] end
local function send(action)
 local n=current()
 if not n or now()-n.seen>5 then notice="Offline - not sent"; return end
 if pending and action~="stop" then notice="Awaiting reply"; return end
 request=request+1
 rednet.send(n.sender,{v=1,kind="command",node=n.data.node,action=action,request=request},protocol)
 pending={id=request,time=now(),sender=n.sender}; notice="Sent: "..action
end
local function draw()
 local w,h=term.getSize()
 term.setBackgroundColor(colors.black); term.clear()
 local function line(y,s,col)
  if y>h then return end
  term.setCursorPos(1,y); term.setTextColor(col or colors.white); term.write(tostring(s):sub(1,w))
 end
 local node=current(); local power=node and node.data.device=="power"
 line(1,"TGt Pocket | "..page..(power and "/2" or "/5"),colors.red)
 local n=current()
 if n then
  local d=n.data; local online=now()-n.seen<=5
  line(2,d.node.." "..(online and "ONLINE" or "OFFLINE"),online and colors.lime or colors.red)
  if power then
   local function on(v) return v and "ON" or "OFF" end
   local function rate(i) return d.flow and d.flow[i] and tostring(d.flow[i].rate) or "?" end
   if page==1 then
    line(3,"Mode: "..d.mode)
    for i=1,2 do local b=d.banks and d.banks[i]; local y=4+(i-1)*4
     line(y,i==1 and "TOP BANK" or "BOTTOM BANK",colors.cyan)
     if b then line(y+1,string.format(b.pct<1 and "%.6f%%" or "%.2f%%",b.pct)); line(y+2,tostring(b.energy).." FE") end
     line(y+3,"Gen "..on(d.gen[i]).." | "..rate(i==1 and 4 or 3).." FE/t")
    end
    line(12,"Lights: "..on(d.lights))
   else
    line(3,"DISTRIBUTION",colors.cyan)
    line(4,"Top main: "..on(d.main0))
    line(5,"Bottom main: "..on(d.main1))
    line(6,"Top load: "..rate(4))
    line(7,"Bottom load: "..rate(3))
    line(8,"Transfer: "..(d.tie==0 and "Isolated" or d.tie==1 and "Bottom > Top" or "Top > Bottom"))
    line(9,"B>T: "..rate(1).." FE/t")
    line(10,"T>B: "..rate(2).." FE/t")
    line(11,"Fault: "..tostring(d.fault or "none"))
   end
  elseif page==1 then
   line(3,d.mode.." "..d.phase); line(4,"Tree: "..tostring(d.tree))
   line(5,"Cycles: "..d.cycles)
   line(12,"Growth: "..(d.growth=="bone" and "Bone meal" or "Natural"))
   line(6,"Saw: "..tostring(d.rpm[1]))
   line(7,"Plant: "..tostring(d.rpm[2]))
   line(8,"Bone: "..tostring(d.rpm[3]))
   line(9,d.remaining and string.format("Time: %.1fs",d.remaining) or "No timer")
   line(10,"Fault: "..tostring(d.fault or "none"))
   line(11,"Version: "..d.version)
  elseif page==2 then
   local count=math.max(1,h-5); local offset=math.max(0,selected-count)
   for i=1,count do local a=actions[i+offset]; if a then line(i+2,(selected==i+offset and "> " or "  ")..(a[2]=="growth_toggle" and (d.growth=="bone" and "Use natural" or "Use bone meal") or a[1]),a[2]=="stop" and colors.red or colors.white) end end
  elseif page==3 then
   local c=d.calibration
   line(3,"Saw: "..c.extendRPM.."/"..c.retractRPM)
   line(4,"Ext/Cut/Ret: "..c.extendTime.."/"..c.cutTime.."/"..c.retractTime)
   line(5,"Plant: "..c.plantRPM.." "..c.plantTime.."s")
   line(6,"Bone: "..c.boneRPM.." "..c.boneTest.."s")
   line(7,"Pause: "..c.bonePause.."s")
   line(8,"Timeout: "..c.boneTimeout.."s")
   line(9,"Locks: "..c.sawLocked.."/"..c.plantLocked.."/"..c.boneLocked)
  elseif page==4 then
   local s=d.supplies
   local c=d.calibration or {}
   line(3,"Growth: "..(d.growth=="bone" and "Bone meal" or "Natural"))
   line(4,"G: Switch (idle only)")
   if not s or not s.ready then line(5,"Inventory unavailable",colors.yellow)
   else
    line(5,"Saplings: "..s.sap,(c.sapLow and s.sap<c.sapLow) and colors.yellow or colors.white)
    line(6," Hopper: "..s.sapH.." Dep: "..s.sapD)
    line(7,"Bone meal: "..s.bone,(c.boneLow and s.bone<c.boneLow) and colors.yellow or colors.white)
    line(8," Hopper: "..s.boneH.." Dep: "..s.boneD)
    line(9,"Slots: "..s.used.."/"..s.slots,s.used>=s.slots and colors.red or colors.white)
    line(10,"Output items: "..s.items)
    line(11,"Recycled: "..tostring(c.recycled or "?"))
    if s.recycleError then line(12,"Recycle error",colors.red) end
   end
  else
   local s=d.supplies
   line(3,"OUTPUT STOCK | Up/Down")
   if not s or not s.ready then line(4,"Inventory unavailable",colors.yellow)
   else
    local items={}
    for id,count in pairs(s.contents or {}) do items[#items+1]={id=id,count=count} end
    table.sort(items,function(a,b) return a.id<b.id end)
    local count=math.max(1,h-6)
    stockOffset=math.max(0,math.min(stockOffset,#items-count))
    if #items==0 then line(4,"Empty") end
    for i=1,count do local item=items[i+stockOffset]; if item then line(i+3,item.count.." "..item.id:gsub("^minecraft:","")) end end
   end
  end
 else line(3,"No machines found") end
 line(h-2,notice,colors.yellow)
 line(h-1,power and "Tab page | N next node" or "Tab page | G growth | N next")
 line(h,power and "Read only | Q exit" or "X STOP | Enter run | Q exit")
end
rednet.broadcast({v=1,kind="discover"},protocol)
local timer=os.startTimer(1)
while true do
 draw()
 local e,a,b,c=os.pullEvent()
 if e=="timer" and a==timer then
  rednet.broadcast({v=1,kind="discover"},protocol); timer=os.startTimer(1)
  if pending and now()-pending.time>5 then pending=nil; notice="No reply - check status" end
 elseif e=="rednet_message" and c==protocol and type(b)=="table" and b.v==1 then
  if b.kind=="status" and (b.device=="tree" or b.device=="power") then
   if not nodes[a] then ids[#ids+1]=a end
   nodes[a]={sender=a,data=b,seen=now()}
  elseif b.kind=="ack" and pending and a==pending.sender and b.request==pending.id then
   pending=nil; notice=b.ok and "Command accepted" or (b.reason or "Rejected")
  end
 elseif e=="key" then
  local n=current(); local power=n and n.data.device=="power"
  if a==keys.q then break
  elseif a==keys.x and not power then send("stop")
  elseif a==keys.g and not power then send("growth_toggle")
  elseif a==keys.tab then page=page%(power and 2 or 5)+1
  elseif page==5 and a==keys.up then stockOffset=math.max(0,stockOffset-1)
  elseif page==5 and a==keys.down then stockOffset=stockOffset+1
  elseif a==keys.n and #ids>0 then index=index%#ids+1; stockOffset=0; page=1; selected=1
  elseif page==2 and not power then
   if a==keys.up then selected=(selected-2)%#actions+1
   elseif a==keys.down then selected=selected%#actions+1
   elseif a==keys.enter then send(actions[selected][2]) end
  end
 end
end
term.clear(); term.setCursorPos(1,1)
