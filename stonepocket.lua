local protocol="tgt.stone.cal.v1"
local lava={colors.white,colors.magenta,colors.yellow,colors.pink,colors.lightGray,colors.purple,colors.brown,colors.red}
local water={colors.orange,colors.lightBlue,colors.lime,colors.gray,colors.cyan,colors.blue,colors.green,colors.black}
local gate={colors.white,colors.orange,colors.magenta,colors.lightBlue,colors.yellow,colors.lime,colors.pink,colors.gray}
local modem
for _,n in ipairs(peripheral.getNames()) do if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then modem=n; break end end
assert(modem,"Wireless modem required"); rednet.open(modem)
local i,page,sel=1,1,1
local d,host,seen=nil,nil,0
local notice="Searching..."
local pending=nil
local request=os.epoch("utc")
local expected=nil
local activeAction=nil
local feedback=nil
local confirm=nil
local function send(a,field,value,all)
 if not host or (a~="stop_all" and os.epoch("utc")-seen>5000) then notice="Offline"; return end
 if a~="stop_all" and a~="belt_off" and (pending or d.busy) then notice="Busy"; return end
 request=request+1; rednet.send(host,{kind="command",i=i,action=a,field=field,value=value,all=all,request=request},protocol); pending=os.epoch("utc"); activeAction=a; expected=a=="set" and {field=field,value=value,i=i,all=all} or nil; feedback=nil; notice=expected and ("Saving "..tostring(value).."...") or ("Sent "..a)
end
local function rows()
 if not d then return {} end
 local c=d.cfg.chambers[i]
 if page==1 then return {{"Pulse LAVA","lava"},{"Pulse WATER","water"},{"Extend drill","extend"},{"Retract drill","retract"},{"Close floor","gate_on"},{"Open floor","gate_off"}}
 elseif page==4 then return {{"Run ONE cycle","cycle"},{"Reset ESTOP","reset_stop"}}
 elseif page==2 then local r={}; for _,k in ipairs({"rpm","extend","retract","offset","formation","drain","drop","pulse"}) do r[#r+1]={k..": "..tostring(c[k] or d.cfg[k]),"set",k} end; return r
 else return {{"Belt RPM: "..d.cfg.beltRPM,"set","beltRPM"},{"Belt ON","belt_on"},{"Belt OFF","belt_off"},{"FE engine ON","engine_on"},{"FE engine OFF","engine_off"},{"Lights ON","lights_on"},{"Lights OFF","lights_off"},{"Accel: "..tostring(d.cfg.beltAccel or 3).."s","set","beltAccel"},{"Decel: "..tostring(d.cfg.beltDecel or 3).."s","set","beltDecel"},{"Run-on: "..tostring(d.cfg.beltRun or 10).."s","set","beltRun"},{"FE Run-on: "..tostring(d.cfg.feRun or 10).."s","set","feRun"}} end
end
local editing=nil
local buffer=""
local function activate(r)
 if not r then return end
 if r[2]=="set" then if pending or d.busy then notice="Wait for confirmation"; return end; editing=r[3]; buffer=tostring(d.cfg[r[3]] or d.cfg.chambers[i][r[3]]); notice="Edit value, Enter saves"
 elseif r[2]=="lava" or r[2]=="water" or r[2]=="cycle" or r[2]=="reset_stop" then
  if confirm==r[2]..i then confirm=nil; send(r[2]) else confirm=r[2]..i; notice="Press again to confirm" end
 else confirm=nil; send(r[2]) end
end
local function draw()
 local w,h=term.getSize(); term.setBackgroundColor(colors.black); term.clear()
 local function line(y,s,bg) term.setCursorPos(1,y); term.setBackgroundColor(bg or colors.black); term.setTextColor(colors.white); term.write((s..string.rep(" ",w)):sub(1,w)) end
 line(1,"STONE | CAL v0.1.9",colors.red)
 line(2,"< Cylinder "..i.." >  "..(d and os.epoch("utc")-seen<=5000 and "ON" or "OFF"),colors.blue)
 line(3,({"TEST","TIMING","COLLECTION","AUTO TEST"})[page].." (Tab)",colors.gray)
 local r=rows(); local first=math.max(1,sel-math.max(1,h-9)+1); for j=first,math.min(#r,first+h-10) do local v=r[j]; line(j-first+5,(j==sel and "> " or "  ")..v[1],j==sel and colors.blue or colors.gray) end
 if d then line(h-4,page==3 and ("FE: "..(d.feOn and "ON" or "OFF")..((d.feRemaining or 0)>0 and " "..d.feRemaining.."s" or "")) or ("Hopper: "..d.hopper.." Barrel: "..d.barrel)); line(h-3,page==3 and ("Belt: "..tostring(d.beltSpeed or 0).."/"..tostring(d.beltTarget or 0).." RPM "..((d.beltRemaining or 0)>0 and tostring(d.beltRemaining).."s" or "")) or ("Floor: "..(colors.test(d.left,gate[i]) and "CLOSED" or "OPEN"))) end
 if page==4 and d then line(8,d.phase or "Idle"); line(9,d.latched and "ESTOP LATCHED" or "One cycle only"); line(10,"Check buckets first") end
 line(h-2,editing and ("Value: "..buffer.."_") or notice,not editing and feedback or colors.black); line(h-1,editing and ((editing=="pulse" or editing=="beltRPM" or editing=="beltAccel" or editing=="beltDecel" or editing=="beltRun" or editing=="feRun") and "Enter save / Esc cancel" or "Enter one / A save all") or "Arrows / Enter / Tab"); line(h,"X / TAP ESTOP | Q exit",colors.red)
end
rednet.broadcast({kind="discover"},protocol)
local timer=os.startTimer(1)
while true do
 draw()
 local e,a,b,c=os.pullEvent()
 if e=="timer" and a==timer then rednet.broadcast({kind="discover"},protocol); timer=os.startTimer(1); if pending and os.epoch("utc")-pending>(expected and 5000 or activeAction=="cycle" and 300000 or 35000) then pending=nil; expected=nil; feedback=colors.red; notice="No reply; verify state" end
 elseif e=="rednet_message" and c==protocol and type(b)=="table" then
  if b.kind=="status" and (not host or host==a) then host=a; d=b; seen=os.epoch("utc")
  elseif b.kind=="ack" and a==host and b.request==request then pending=nil
   if expected then
    if b.ok and b.field==expected.field and b.i==expected.i and b.value==expected.value and (not not b.all)==(not not expected.all) then
     if b.field=="pulse" or b.field=="beltRPM" or b.field=="beltAccel" or b.field=="beltDecel" or b.field=="beltRun" or b.field=="feRun" then d.cfg[b.field]=b.value elseif b.all then for n=1,8 do d.cfg.chambers[n][b.field]=b.value end else d.cfg.chambers[b.i][b.field]=b.value end
     notice=(b.all and "All 8 saved: " or "Verified: ")..tostring(b.value); feedback=colors.green
    else notice=b.ok and "Value mismatch!" or tostring(b.notice); feedback=colors.red end
   else notice=b.notice; feedback=b.ok and colors.green or colors.red end
   expected=nil
   rednet.send(host,{kind="discover"},protocol)
  end
 elseif e=="char" and editing then
  if a:match("^[0-9.%-]$") and #buffer<12 then buffer=buffer..a end
 elseif e=="paste" and editing then
  if a:match("^[0-9.%-]+$") and #a<=12 then buffer=a end
 elseif e=="key" and editing then
  if a==keys.delete then buffer=""
  elseif not b and (a==keys.enter or (a==keys.a and editing~="pulse" and editing~="beltRPM" and editing~="beltAccel" and editing~="beltDecel" and editing~="beltRun" and editing~="feRun")) then local v=tonumber(buffer); if v then local field=editing; editing=nil; send("set",field,v,a==keys.a) else notice="Invalid number" end
  elseif a==keys.backspace then buffer=buffer:sub(1,-2)
  elseif a==keys.escape then editing=nil; notice="Cancelled"
  elseif a==keys.x then editing=nil; send("stop_all") end
 elseif e=="key" then
  if a==keys.x then send("stop_all")
  elseif a==keys.q then break
  elseif a==keys.left then i=(i-2)%8+1; confirm=nil
  elseif a==keys.right then i=i%8+1; confirm=nil
  elseif a==keys.tab then page=page%4+1; sel=1; confirm=nil
  elseif a==keys.up then sel=math.max(1,sel-1); confirm=nil
  elseif a==keys.down then sel=math.min(math.max(1,#rows()),sel+1); confirm=nil
  elseif a==keys.enter and not b then activate(rows()[sel]) end
 elseif e=="mouse_click" and a==1 then
  editing=nil
  if c==select(2,term.getSize()) then send("stop_all")
  elseif c==2 then i=(b<=select(1,term.getSize())/2 and (i-2)%8+1 or i%8+1); confirm=nil
  elseif c==3 then page=page%4+1; sel=1; confirm=nil
  elseif c>=5 and c<select(2,term.getSize())-4 then local first=math.max(1,sel-math.max(1,select(2,term.getSize())-9)+1); local n=first+c-5; if rows()[n] then sel=n; activate(rows()[sel]) end end
 end
end
term.setBackgroundColor(colors.black); term.clear(); term.setCursorPos(1,1)
