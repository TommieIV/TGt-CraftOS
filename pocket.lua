-- TGt CraftOS Pocket v0.6.6
local function flightPanel()
-- AIR pocket v0.1.9
local protocol="tgt.air.v1"
local modem=assert(peripheral.find("modem",function(n,m) return m.isWireless() end),"Wireless modem required")
rednet.open(peripheral.getName(modem))
local id,s,last=nil,nil,0
local held={}; local setup=false; local axis,field=1,1
local edit=nil
local pending=nil; local pendingAt=0; local retryAt=0; local seq=0; local notice=""
local rebootAt,rebootRequest,rebootNotice,rebootSentAt=nil,nil,"",0
local magnetWanted=nil; local magnetSince=0; local magnetRetry=0; local magnetNotice=""; local modeWanted=nil; local modeSince=0; local modeRetry=0; local modeNotice=""
local mapping={[keys.up]={1,1},[keys.down]={1,-1},[keys.a]={2,-1},[keys.d]={2,1},[keys.w]={3,1},[keys.s]={3,-1}}
local fields={"reverse","max","rise","ret","bump","init"}; local labels={"LIFT","YAW","FWD"}
local function send(m) if id then rednet.send(id,m,protocol) end end
local function requestReboot()
 if not id or not s or os.epoch("utc")-last>1500 then rebootNotice="Aircraft offline";return end
 if not s.rebootSupported then rebootNotice="Update aircraft first";return end
 if rebootRequest then rebootNotice="Awaiting reboot reply";return end
 if not rebootAt or os.epoch("utc")-rebootAt>5000 then rebootAt=os.epoch("utc");rebootNotice="Land, stop; R again";return end
 rebootAt=nil;rebootRequest=tostring(os.getComputerID())..":"..os.epoch("utc")
 held={};rebootSentAt=os.epoch("utc");send({kind="reboot",request=rebootRequest});rebootNotice="Reboot requested"
end
local function axes() if setup or modeWanted~=nil or (s and s.trim) then return {0,0,0} end; local function pair(pos,neg) local a,b=held[pos],held[neg]; if a and b then return a>b and 1 or -1 elseif a then return 1 elseif b then return -1 else return 0 end end; return {0,pair(keys.d,keys.a),pair(keys.w,keys.s)} end
local function draw()
 term.setBackgroundColor(colors.black); term.clear(); term.setCursorPos(1,1); term.setTextColor(colors.cyan); term.setBackgroundColor(colors.red); term.setTextColor(colors.white); term.write((" TGt | AIR-001"..string.rep(" ",term.getSize())):sub(1,term.getSize())); term.setBackgroundColor(colors.black); term.setCursorPos(1,2); print("Q: return to machines")
 term.setTextColor(colors.white)
 if not s or os.epoch("utc")-last>1500 then print("Searching / link lost"); return end
 if s.version~="0.1.8" then print("Update aircraft to 0.1.8"); return end
 if setup then
 print("CALIBRATION "..labels[axis]); print("Left/right: motor")
 for j,k in ipairs(fields) do if j<=5 or axis==1 then local v=s.cfg[k][axis]; print((j==field and "> " or "  ")..({"Reverse","Max RPM","Ramp up","Ramp down","Bump RPM","Init RPM"})[j]..": "..(j==field and edit~=nil and edit.."_" or ((j==3 or j==4) and v==0 and "INSTANT" or tostring(v)))) end end
 print("Enter: edit / save"); print("0 = instant ramp"); print("B: all ramps instant"); print("T: flight  X: stop"); print(notice)
 else
 for i=1,3 do term.setBackgroundColor(colors.gray); term.setTextColor(colors.white); local w=term.getSize(); local line=string.format(" %s %d / %d RPM",labels[i],math.floor(s.rpm[i]+0.5),s.actual[i]); print((line..string.rep(" ",w)):sub(1,w)); term.setBackgroundColor(colors.black); if s.errors[i]~="" then term.setTextColor(colors.red); print("! Motor "..i.." error"); term.setTextColor(colors.white) end end
 print("Cruise:"..(s.cruise and "ON" or "OFF").." Bump:"..(s.trim and "ON" or "OFF")); print(s.trim and "Yaw/Fwd: bump" or "Yaw/Fwd: ramp"); print("Up/Dn: lift bump always"); print("A/D: yaw  W/S: travel"); print("C: cruise F: bump T: setup"); print("M: Magnet "..(s.magnet and "ON" or "OFF")..(magnetWanted~=nil and "..." or "")); print("X: ALL STOP | R: reboot"); print(modeWanted~=nil and "Switching mode..." or (magnetNotice~="" and magnetNotice or modeNotice))
 end
 if rebootNotice~="" then print(rebootNotice) end
end
local timer=os.startTimer(0.05)
while true do
 local e,a,b,c=os.pullEvent()
 if e=="key" and a==keys.q then held={}; send({kind="input",axes={0,0,0}}); return
 elseif e=="timer" and a==timer then
 if not id or os.epoch("utc")-last>1500 then id=nil; held={}; if pending then pending=nil; notice="Save not confirmed" end; rednet.broadcast({kind="discover"},protocol) else send({kind="input",axes=axes()}) end
 if rebootRequest and (not id or os.epoch("utc")-rebootSentAt>5000) then rebootRequest=nil;rebootNotice="No reply; check aircraft" end
 if pending then local now=os.epoch("utc"); if now-pendingAt>4000 then pending=nil; notice="Save timeout - retry" elseif now-retryAt>400 then send(pending); retryAt=now end end
 if modeWanted~=nil then local now=os.epoch("utc"); if now-modeSince>4000 then modeWanted=nil; modeNotice="Mode timeout - retry" elseif now-modeRetry>=250 then send({kind="trim",value=modeWanted}); modeRetry=now end end
 if magnetWanted~=nil then local now=os.epoch("utc"); if now-magnetSince>4000 then magnetWanted=nil; magnetNotice="Magnet not confirmed" elseif now-magnetRetry>=250 then send({kind="magnet",value=magnetWanted}); magnetRetry=now end end
 draw(); timer=os.startTimer(0.05)
 elseif e=="rednet_message" and c==protocol and a==id and type(b)=="table" and b.kind=="reboot_ack" and rebootRequest and b.request==rebootRequest then rebootRequest=nil;rebootNotice=b.reason or "Reboot reply"
 elseif e=="rednet_message" and c==protocol and type(b)=="table" and b.kind=="status" and b.node=="AIR-001" and (not id or id==a) then id=a; s=b; last=os.epoch("utc"); if magnetWanted~=nil and b.magnet==magnetWanted then magnetWanted=nil; magnetNotice="Magnet confirmed" end; if modeWanted~=nil and b.trim==modeWanted then modeWanted=nil; modeNotice="Mode confirmed" end; if pending and b.cfg and b.cfg[pending.field] and b.cfg[pending.field][pending.axis]==pending.value then pending=nil; edit=nil; notice="Saved" end
 elseif e=="char" and not pending and edit~=nil and a:match("^%d$") then edit=(edit..a):sub(1,4)
 elseif e=="key_up" then local started=held[a]; held[a]=nil; if not setup then send({kind="input",axes=axes()});  end
 elseif e=="key" then
 if a==keys.r and not b and not setup then requestReboot()
 elseif a==keys.x then held={}; modeWanted=nil; send({kind="stop"})
 elseif a==keys.t and not b then setup=not setup; held={}; edit=nil; pending=nil; notice=""; send({kind="input",axes=axes()})
 elseif setup then
 if pending then if a==keys.escape then pending=nil; notice="Save cancelled" else notice="Waiting for save" end
 elseif edit~=nil then
 if a==keys.backspace then edit=edit:sub(1,-2) elseif a==keys.enter and not b then if tonumber(edit) and id then local k=fields[field]; local v=tonumber(edit); local lo=(k=="max" or k=="bump") and 1 or 0; local hi=(k=="max" or k=="bump" or k=="init") and 256 or 2048; if v<lo or v>hi then notice="Range "..lo.."-"..hi else seq=seq+1; pending={kind="config",axis=axis,field=k,value=v,request=seq}; pendingAt=os.epoch("utc"); retryAt=pendingAt; notice="Saving..."; send(pending) end else notice="Enter a number" end elseif a==keys.escape then edit=nil end
 elseif a==keys.b and not b then send({kind="snappy"})
 elseif a==keys.enter and field>1 and not b then edit=""
 elseif a==keys.left then axis=(axis+1)%3+1; field=math.min(field,axis==1 and 6 or 5) elseif a==keys.right then axis=axis%3+1; field=math.min(field,axis==1 and 6 or 5) elseif a==keys.up then local n=axis==1 and 6 or 5; field=(field+n-2)%n+1 elseif a==keys.down then field=field%(axis==1 and 6 or 5)+1
 elseif a==keys.enter and field==1 and not b then if s then seq=seq+1; pending={kind="config",axis=axis,field="reverse",value=not s.cfg.reverse[axis],request=seq}; pendingAt=os.epoch("utc"); retryAt=pendingAt; send(pending) end
 end
 elseif a==keys.m and not b and id and s and s.version=="0.1.8" then if magnetWanted==nil then magnetWanted=not s.magnet; magnetSince=os.epoch("utc"); magnetRetry=magnetSince; magnetNotice=""; send({kind="magnet",value=magnetWanted}) end
 elseif a==keys.c and not b then send({kind="cruise"}) elseif a==keys.f and not b and s and id then held={}; if modeWanted==nil then modeWanted=not s.trim; modeSince=os.epoch("utc"); modeRetry=modeSince; send({kind="trim",value=modeWanted}) end elseif mapping[a] and not held[a] and not b and modeWanted==nil then held[a]=os.epoch("utc"); if mapping[a][1]==1 or (s and s.trim) then send({kind="bump",axis=mapping[a][1],dir=mapping[a][2]}) else send({kind="input",axes=axes()}) end end
 end
end

end

local protocol,boneProtocol,cmdProtocol="tgt.craftos.v1","tgt.bone.v1","tgt.command.v1"
local function openModems()
 local opened=false
 for _,n in ipairs(peripheral.getNames()) do
  if peripheral.getType(n)=="modem" then
   local ok,wireless=pcall(peripheral.call,n,"isWireless")
   if ok and wireless then
    local ready=pcall(rednet.open,n)
    opened=opened or ready
   end
  end
 end
 return opened
end
if not openModems() then error("Wireless modem required") end
local nodes,ids,farms,cmdHosts={},{},{},{}
local index,page,request=1,1,0
local notice="Discovering..."
local pending
local actions={{"START AUTO","start"},{"STOP ALL","stop"},{"Extend saw","extend"},{"Retract saw","retract"},{"Full cut cycle","cut"},{"Plant sapling","plant"},{"Bone pulse","bone"},{"Bone repeat","bone_repeat"},{"Toggle growth","growth_toggle"}}
local selected=1
local stockOffset=0
local function now() return os.epoch("utc")/1000 end
local function current() return nodes[ids[index]] end
local chamber=1
local rebootConfirm=nil
local function send(action,i,value)
 local n=current()
 if not n or now()-n.seen>5 then notice="Offline - not sent"; return end
 if pending and action~="stop" and action~="estop" then notice="Awaiting reply"; return end
 request=request+1
 rednet.send(n.sender,{v=1,kind="command",node=n.data.node,action=action,i=i,value=value,request=request},protocol)
 pending={id=request,time=now(),sender=n.sender}; notice="Sent: "..action
end
local function requestStationReboot()
 local n=current()
 if not n or now()-n.seen>5 then notice="Offline - not sent";return end
 if rebootConfirm and rebootConfirm.sender==n.sender and now()-rebootConfirm.time<5 then rebootConfirm=nil;send("reboot")
 else rebootConfirm={sender=n.sender,time=now()};notice="Confirm reboot" end
end
local hits={}
local view="home"
local openFlight=false
local openBone=nil
local openOrders=false
local openCommand=nil
local nodeOffset,homeIndex=0,1
local homeRows={}
local function farmName(id)
 local number=id:match("^[Bb][Oo][Nn][Ee][_-]?(%d+)$")
 return number and "BONE "..number or id
end
local function stationRows()
 local rows={}
 for i,id in ipairs(ids) do
  local n=nodes[id]
  rows[#rows+1]={name=n.data.node,machine=i,online=now()-n.seen<=5,key="machine:"..id}
 end
 for id,f in pairs(farms) do
  rows[#rows+1]={name=farmName(id),farm=id,online=f.seen~=nil and now()-f.seen<6.5,key="farm:"..id}
 end
 for id,n in pairs(cmdHosts) do
  rows[#rows+1]={name=n.name,command=id,online=now()-n.seen<6.5,key="command:"..id}
 end
 table.sort(rows,function(a,b)
  local x,y=a.name:upper(),b.name:upper()
  if x==y then return a.key<b.key end
  return x<y
 end)
 return rows
end
local function choose(i)
 if not nodes[ids[i]] then return end
 index=i; page=1; selected=1; stockOffset=0; rebootConfirm=nil; view="detail"
end
local function chooseHome(row)
 if not row then return end
 if row.farm then openBone=row.farm elseif row.command then openCommand=row.command else choose(row.machine) end
end
local function draw()
 local w,h=term.getSize()
 hits={}
 term.setBackgroundColor(colors.black); term.clear()
 local function put(x,y,width,str,fg,bg)
  if y<1 or y>h or width<1 then return end
  term.setCursorPos(x,y); term.setTextColor(fg or colors.white); term.setBackgroundColor(bg or colors.gray)
  term.write((tostring(str)..string.rep(" ",width)):sub(1,width))
 end
 local function button(x,y,width,label,fn,bg)
  put(x,y,width,label,colors.white,bg)
  hits[#hits+1]={x=x,y=y,w=width,fn=fn}
 end
 local function card(y,title,lines,bg)
  bg=bg or colors.gray
  put(1,y,w," "..title,colors.lightGray,bg)
  for i,v in ipairs(lines) do put(1,y+i,w," "..v,colors.white,bg) end
 end
 local function on(v) return v and "ON" or "OFF" end
 local function bar(y,pct)
  local width=w-2; local n=math.max(0,math.min(width,math.floor(width*pct/100+0.5)))
  put(1,y,w,"",colors.white,colors.gray); put(2,y,width,"",colors.white,colors.lightGray)
  if n>0 then put(2,y,n,"",colors.white,pct<30 and colors.orange or colors.green) end
 end
 local n=current(); local d=n and n.data; local power=d and d.device=="power"
 put(1,1,w," TGt | POCKET v0.6.6",colors.white,colors.red)
 if view=="home" or not n then
  local previous=homeRows[homeIndex]
  homeRows=stationRows()
  if previous then for i,row in ipairs(homeRows) do if row.key==previous.key then homeIndex=i; break end end end
  homeIndex=math.max(1,math.min(homeIndex,#homeRows))
  local online=0
  for _,row in ipairs(homeRows) do if row.online then online=online+1 end end
  put(1,2,w," STATIONS  "..online.."/"..#homeRows.." ONLINE",colors.lightGray,colors.black)
  local count=math.max(1,h-7)
  nodeOffset=math.max(0,math.min(nodeOffset,math.max(0,#homeRows-count)))
  if homeIndex<=nodeOffset then nodeOffset=homeIndex-1 end
  if homeIndex>nodeOffset+count then nodeOffset=homeIndex-count end
  for i=1,count do
   local j=i+nodeOffset; local row=homeRows[j]
   if row then
    local state=row.online and "ONLINE" or "OFFLINE"
    local prefix=j==homeIndex and "> " or "  "
    local width=math.max(1,w-#state-1)
    local name=(prefix..row.name..string.rep(" ",width)):sub(1,width)
    button(1,i+2,w,name.." "..state,function() homeIndex=j; chooseHome(row) end,row.online and colors.green or colors.gray)
   end
  end
  if #homeRows==0 then put(1,4,w," Searching for stations...",colors.lightGray,colors.black) end
  button(1,h-4,w," WORK ORDERS >",function() openOrders=true end,colors.orange)
  button(1,h-3,w," AIR-001 | FLIGHT >",function() openFlight=true end,colors.cyan)
  put(1,h-1,w," Up/Down | Enter or click",colors.lightGray,colors.black)
 else
  button(1,2,w," < HOME",function() view="home" end,colors.blue)
  local online=now()-n.seen<=5
  put(1,3,w," "..d.node.." "..(online and "ONLINE" or "OFFLINE"),colors.white,online and colors.green or colors.red)
  local stone=d.device=="stone"
  local tabs=stone and {"AUTO","STOCK","SERVICE"} or power and {"HOME","GRID","GEN"} or {"HOME","CTRL","CAL","SUP","STK"}
  for i,label in ipairs(tabs) do local x=math.floor((i-1)*w/#tabs)+1; local width=math.floor(i*w/#tabs)-x+1; local j=i
   button(x,4,width,label,function() page=j end,page==i and colors.blue or colors.gray)
  end
  if stone then
   local half=math.floor(w/2)
   put(1,5,w,d.mode.." | "..tostring(d.stock.count).." items",colors.white,colors.black)
   if page==1 then
    for i=1,8 do local j=i; local c=d.chambers[j]; local x=(i-1)%2==0 and 1 or half+1; local y=6+math.floor((i-1)/2)*2; local width=x==1 and half or w-half
     button(x,y,width,"C"..j.." "..(c.enabled and "ON" or "OFF"),function() send(c.enabled and "disable" or "enable",j) end,c.enabled and colors.green or colors.gray)
     put(x,y+1,width,c.phase,colors.white,colors.black)
    end
    button(1,14,half,"START ALL",function() send("start") end,colors.green); button(half+1,14,w-half,"STOP ALL",function() send("stop") end,colors.gray)
    button(1,15,half,"Offset -",function() send("offset",nil,math.max(0,d.offset-0.5)) end); button(half+1,15,w-half,"Offset +",function() send("offset",nil,math.min(30,d.offset+0.5)) end)
    put(1,16,w,"Offset "..d.offset.."s | Belt "..d.belt,colors.white,colors.black)
   elseif page==2 then
    local low,high=d.lowStacks or 8,d.highStacks or 16
    put(1,6,w,"Cobble: "..string.format("%.1f",d.stock.count/64).." stacks",colors.white,colors.gray)
    put(1,8,w,"Start below: "..low.." stacks",colors.white,colors.black)
    button(1,9,half," - 1",function() send("stock_low",nil,math.max(0,low-1)) end); button(half+1,9,w-half," + 1",function() send("stock_low",nil,low+1) end)
    put(1,11,w,"Stop at: "..high.." stacks",colors.white,colors.black)
    button(1,12,half," - 1",function() send("stock_high",nil,high-1) end); button(half+1,12,w-half," + 1",function() send("stock_high",nil,high+1) end)
    button(1,14,w,d.stockMode and "STOCK AUTO ARMED" or "ENABLE STOCK AUTO",function() send("stock_auto") end,colors.green)
    button(1,15,w,"STOP ALL",function() send("stop") end,colors.gray)
   else
    button(1,6,half,"< C"..chamber,function() chamber=(chamber-2)%8+1 end); button(half+1,6,w-half,"C"..chamber.." >",function() chamber=chamber%8+1 end)
    local rows={{"Extend","extend","Retract","retract"},{"Lava pulse","lava","Water pulse","water"},{"Close floor","gate_on","Open floor","gate_off"},{"Belt ON","belt_on","Belt OFF","belt_off"},{"FE ON","engine_on","FE OFF","engine_off"}}
    for j,a in ipairs(rows) do button(1,6+j,half,a[1],function() send(a[2],chamber) end); button(half+1,6+j,w-half,a[3],function() send(a[4],chamber) end) end
    button(1,13,w,"Reset ESTOP / home",function() send("reset_stop") end,colors.gray)
   end
   button(1,h-3,half,"LIGHTS "..on(d.lights),function() send(d.lights and "lights_off" or "lights_on") end); button(half+1,h-3,w-half,"ESTOP",function() send("estop") end,colors.red)
  elseif power then
   local function rate(i) return d.flow and d.flow[i] and tostring(d.flow[i].rate) or "?" end
   if page==1 then
    for i=1,2 do local b=d.banks and d.banks[i]; local y=6+(i-1)*5
     card(y,i==1 and "TOP BANK" or "BOTTOM BANK",{b and string.format(b.pct<1 and "%.6f%%" or "%.2f%%",b.pct) or "No data","",b and tostring(b.energy).." FE" or "--","Gen "..on(d.gen[i]).." | "..rate(i==1 and 4 or 3).." FE/t"})
     if b then bar(y+2,b.pct) end
    end
    local half=math.floor(w/2)
    button(1,16,half," LIGHTS "..on(d.lights),function() send(d.lights and "lights_off" or "lights_on") end,d.lights and colors.green or colors.gray)
    if type(d.dam)=="boolean" then button(half+1,16,w-half,d.dam and " DAM CLOSED" or " DAM OPEN",function() send(d.dam and "dam_open" or "dam_close") end,d.dam and colors.cyan or colors.gray) end
    put(1,5,w," "..d.mode,colors.lightGray,colors.black)
   elseif page==2 then
    button(1,6,w," TOP MAIN "..on(d.main0),function() send(d.main0 and "top_main_off" or "top_main_on") end,d.main0 and colors.green or colors.gray)
    put(1,7,w," "..rate(4).." FE/t",colors.white,colors.black)
    button(1,8,w," BOTTOM MAIN "..on(d.main1),function() send(d.main1 and "bottom_main_off" or "bottom_main_on") end,d.main1 and colors.green or colors.gray)
    put(1,9,w," "..rate(3).." FE/t",colors.white,colors.black)
    button(1,11,w," ISOLATE BANKS",function() send("tie_off") end,d.tie==0 and colors.green or colors.gray)
    button(1,12,w," BOTTOM > TOP",function() send("tie_bt") end,d.tie==1 and colors.green or colors.gray)
    put(1,13,w," "..rate(1).." FE/t",colors.white,colors.black)
    button(1,14,w," TOP > BOTTOM",function() send("tie_tb") end,d.tie==2 and colors.green or colors.gray)
    put(1,15,w," "..rate(2).." FE/t",colors.white,colors.black)
    button(1,16,w,d.autoTie and "AUTO TIE ACTIVE" or "ENABLE AUTO TIE",function() send("tie_auto") end,d.autoTie and colors.green or colors.gray)
   else
    button(1,6,w," MODE: "..d.mode,function() send(d.mode=="AUTO" and "manual" or "auto") end,colors.blue)
    button(1,9,w," TOP CLUTCH "..on(d.gen[1]),function() send(d.gen[1] and "top_gen_off" or "top_gen_on") end,d.gen[1] and colors.green or colors.gray)
    button(1,11,w," BOTTOM CLUTCH "..on(d.gen[2]),function() send(d.gen[2] and "bottom_gen_off" or "bottom_gen_on") end,d.gen[2] and colors.green or colors.gray)
    put(1,13,w,d.mode=="AUTO" and " Select MANUAL first" or " Manual clutch control",colors.yellow,colors.black)
    put(1,15,w,tostring(d.fault or "No fault"),colors.white,d.fault and colors.red or colors.gray)
   end
  elseif page==1 then
   card(6,d.mode or "STATUS",{d.phase or "--","Tree: "..(d.tree and "Detected" or "Not detected"),"Cycles: "..tostring(d.cycles),"Growth: "..(d.growth=="bone" and "Bone meal" or "Natural")},d.fault and colors.red or colors.gray)
   local rpm=d.rpm or {}
   card(12,"MOTORS",{"Saw "..tostring(rpm[1]).." | Plant "..tostring(rpm[2]),"Bone "..tostring(rpm[3]),d.remaining and string.format("Time: %.1fs",d.remaining) or "No timer"})
   local half=math.floor(w/2)
   button(1,16,half," START AUTO",function() send("start") end,colors.green)
   button(half+1,16,w-half," STOP ALL",function() send("stop") end,colors.red)
  elseif page==2 then
   local count=math.max(1,h-9); local offset=math.max(0,selected-count)
   for i=1,count do local j=i+offset; local a=actions[j]; if a then
    local label=a[2]=="growth_toggle" and (d.growth=="bone" and "Use natural" or "Use bone meal") or a[1]
    button(1,i+5,w,(selected==j and "> " or "  ")..label,function() selected=j; send(a[2]) end,a[2]=="stop" and colors.red or selected==j and colors.blue or colors.gray)
   end end
  elseif page==3 then
   local c=d.calibration or {}
   card(6,"SAW",{"RPM "..tostring(c.extendRPM).."/"..tostring(c.retractRPM),"Ext/Cut/Ret "..tostring(c.extendTime).."/"..tostring(c.cutTime).."/"..tostring(c.retractTime)})
   card(10,"PLANT / BONE",{"Plant "..tostring(c.plantRPM).." "..tostring(c.plantTime).."s","Bone "..tostring(c.boneRPM).." "..tostring(c.boneTest).."s","Pause "..tostring(c.bonePause).."s","Timeout "..tostring(c.boneTimeout).."s","Locks "..tostring(c.sawLocked).."/"..tostring(c.plantLocked).."/"..tostring(c.boneLocked)})
  elseif page==4 then
   local s=d.supplies; local c=d.calibration or {}
   if s and s.ready then
    card(6,"SAPLINGS",{tostring(s.sap).." total","H:"..s.sapH.." D:"..s.sapD},c.sapLow and s.sap<c.sapLow and colors.orange or colors.gray)
    card(9,"BONE MEAL",{tostring(s.bone).." total","H:"..s.boneH.." D:"..s.boneD},c.boneLow and s.bone<c.boneLow and colors.orange or colors.gray)
    card(12,"OUTPUT",{s.used.."/"..s.slots.." slots | "..s.items.." items","Recycled: "..tostring(c.recycled or "?"),s.recycleError and "Recycle error" or ""},s.used>=s.slots and colors.red or colors.gray)
   else card(6,"SUPPLIES",{"Inventory unavailable"}) end
   button(1,16,w," Growth: "..(d.growth=="bone" and "BONE" or "NATURAL"),function() send("growth_toggle") end,colors.blue)
  else
   local s=d.supplies; local items={}
   if s and s.ready then for id,count in pairs(s.contents or {}) do items[#items+1]={id=id,count=count} end end
   table.sort(items,function(a,b) return a.id<b.id end)
   local count=math.max(1,h-9); stockOffset=math.max(0,math.min(stockOffset,#items-count))
   put(1,6,w," OUTPUT STOCK",colors.lightGray,colors.gray)
   for i=1,count do local item=items[i+stockOffset]; if item then put(1,i+6,w," "..item.count.." "..item.id:gsub("^minecraft:",""),colors.white,i%2==0 and colors.gray or colors.black) end end
   if #items==0 then put(1,7,w,s and s.ready and " Empty" or " Inventory unavailable",colors.white,colors.gray) end
   button(1,h-3,math.floor(w/2)," ^ UP",function() stockOffset=math.max(0,stockOffset-1) end)
   button(math.floor(w/2)+1,h-3,w-math.floor(w/2)," v DOWN",function() stockOffset=stockOffset+1 end)
  end
  put(1,h-1,w,power and "L lights | D dam | N next" or "X STOP | N next | Tab",colors.lightGray,colors.black)
 end
 put(1,h-2,w,notice,colors.yellow,colors.black)
 if view=="detail" then
  local half=math.floor(w/2)
  button(1,h,half,rebootConfirm and " CONFIRM" or " REBOOT (R)",requestStationReboot,colors.orange)
  button(half+1,h,w-half," BACK (Q)",function() view="home";rebootConfirm=nil end,colors.gray)
 else put(1,h,w,"O jobs | F air | Q exit",colors.lightGray,colors.black) end
end
local timer
local function refresh()
 -- A child panel runs its own event loop and can consume our old timer.
 -- Always replace it and re-open the modem after returning.
 if timer then os.cancelTimer(timer) end
 if openModems() then
  rednet.broadcast({v=1,kind="discover"},protocol)
  rednet.broadcast({v=1,kind="discover"},boneProtocol)
  rednet.broadcast({v=1,kind="discover"},cmdProtocol)
 end
 timer=os.startTimer(1)
end
local function launch(program,label,fn,arg)
 if not fn and not shell.resolveProgram(program) then
  notice="Install: tgt install "..program
  refresh()
  return
 end
 if timer then os.cancelTimer(timer); timer=nil end
 pending=nil; rebootConfirm=nil
 local ok,result=pcall(fn or function() if arg then return shell.run(program,arg) else return shell.run(program) end end)
 notice=ok and result~=false and (label.." closed") or (label.." error - retry")
 view="home"; refresh()
end
refresh()
while true do
 if openOrders then openOrders=false; launch("workorders","Work orders") end
 if openBone then local farm=openBone; openBone=nil; launch("bonepocket",farmName(farm),nil,farm) end
 if openFlight then openFlight=false; launch(nil,"Flight panel",flightPanel) end
 if openCommand then local host=openCommand;openCommand=nil;launch("cmdpocket","Command control",nil,tostring(host)) end
 draw()
 local e,a,b,c=os.pullEvent()
 if e=="timer" and a==timer then
  refresh()
  if rebootConfirm and now()-rebootConfirm.time>=5 then rebootConfirm=nil end
  if pending and now()-pending.time>5 then pending=nil; notice="No reply - check status" end
 elseif e=="rednet_message" and c==protocol and type(b)=="table" and b.v==1 then
  if b.kind=="status" and (b.device=="tree" or b.device=="power" or b.device=="stone") then
   if not nodes[a] then ids[#ids+1]=a end
   nodes[a]={sender=a,data=b,seen=now()}
   if notice=="Discovering..." then notice="Select a station" end
  elseif b.kind=="ack" and pending and a==pending.sender and b.request==pending.id then
   if b.ok and type(b.lights)=="boolean" and nodes[a] and nodes[a].data.device=="power" then nodes[a].data.lights=b.lights end
   if b.ok and type(b.dam)=="boolean" and nodes[a] and nodes[a].data.device=="power" then nodes[a].data.dam=b.dam end
   if b.ok and nodes[a] and nodes[a].data.device=="power" then
    for _,k in ipairs({"main0","main1","gen","tie","mode","autoTie"}) do if b[k]~=nil then nodes[a].data[k]=b[k] end end
   end
   pending=nil; notice=b.ok and "Command accepted" or (b.reason or "Rejected")
  end
 elseif e=="rednet_message" and c==boneProtocol and type(b)=="table" and b.v==1 and type(b.farm)=="string" and b.farm~="" then
  if b.kind=="controller" and type(b.stocks)=="table" then
   farms[b.farm]={sender=a,seen=now()}
   if notice=="Discovering..." then notice="Select a station" end
  elseif b.kind=="worker" and type(b.name)=="string" then
   -- Expose a discovered farm even if only its turtles are reachable.
   -- Only the controller's heartbeat can mark the farm ONLINE.
   farms[b.farm]=farms[b.farm] or {}
  end
 elseif e=="rednet_message" and c==cmdProtocol and type(b)=="table" and b.v==1 and b.kind=="status" and type(b.node)=="string" then
  cmdHosts[a]={name=b.node,seen=now()}
  if notice=="Discovering..." then notice="Select a station" end
 elseif e=="mouse_click" and a==1 then
  for _,hit in ipairs(hits) do if c==hit.y and b>=hit.x and b<hit.x+hit.w then hit.fn(); break end end
 elseif e=="mouse_scroll" and view=="home" then
  homeIndex=math.max(1,math.min(#homeRows,homeIndex+a))
 elseif e=="key" then
  local n=current(); local power=n and n.data.device=="power"; local stone=n and n.data.device=="stone"
  if a==keys.q then
   if view=="detail" then view="home" else break end
  elseif a==keys.m then view="home"
  elseif view=="home" then
   if a==keys.o then openOrders=true
   elseif a==keys.f then openFlight=true
   elseif a==keys.up then homeIndex=math.max(1,homeIndex-1)
   elseif a==keys.down then homeIndex=math.max(1,math.min(#homeRows,homeIndex+1))
   elseif a==keys.enter and not b then chooseHome(homeRows[homeIndex]) end
  elseif a==keys.r and not b and n then
   requestStationReboot()
  elseif a==keys.d and power and type(n.data.dam)=="boolean" then send(n.data.dam and "dam_open" or "dam_close")
  elseif a==keys.l and power then send(n.data.lights and "lights_off" or "lights_on")
  elseif a==keys.x and stone then send("estop")
  elseif a==keys.x and not power then send("stop")
  elseif a==keys.g and not power and not stone then send("growth_toggle")
  elseif a==keys.tab then page=page%(stone and 3 or power and 3 or 5)+1
  elseif page==5 and a==keys.up then stockOffset=math.max(0,stockOffset-1)
  elseif page==5 and a==keys.down then stockOffset=stockOffset+1
  elseif a==keys.n and #ids>0 then choose(index%#ids+1)
  elseif page==2 and not power and not stone then
   if a==keys.up then selected=(selected-2)%#actions+1
   elseif a==keys.down then selected=selected%#actions+1
   elseif a==keys.enter then send(actions[selected][2]) end
  end
 end
end
term.clear(); term.setCursorPos(1,1)

