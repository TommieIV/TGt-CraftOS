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
 term.setBackgroundColor(colors.black); term.clear(); term.setCursorPos(1,1); term.setTextColor(colors.cyan); print("TGt | AIR-001")
 term.setTextColor(colors.white)
 if not s or os.epoch("utc")-last>1500 then print("Searching / link lost"); return end
 if s.version~="0.1.8" then print("Update aircraft to 0.1.8"); return end
 if setup then
 print("CALIBRATION "..labels[axis]); print("Left/right: motor")
 for j,k in ipairs(fields) do if j<=5 or axis==1 then local v=s.cfg[k][axis]; print((j==field and "> " or "  ")..({"Reverse","Max RPM","Ramp up","Ramp down","Bump RPM","Init RPM"})[j]..": "..(j==field and edit~=nil and edit.."_" or ((j==3 or j==4) and v==0 and "INSTANT" or tostring(v)))) end end
 print("Enter: edit / save"); print("0 = instant ramp"); print("B: all ramps instant"); print("T: flight  X: stop"); print(notice)
 else
 for i=1,3 do print(string.format("%s %d / %d RPM",labels[i],math.floor(s.rpm[i]+0.5),s.actual[i])); if s.errors[i]~="" then print("! Motor "..i.." error") end end
 print("Cruise:"..(s.cruise and "ON" or "OFF").." Bump:"..(s.trim and "ON" or "OFF")); print(s.trim and "Yaw/Fwd: bump" or "Yaw/Fwd: ramp"); print("Up/Dn: lift bump always"); print("A/D: yaw  W/S: travel"); print("C: cruise F: bump T: setup"); print("M: Magnet "..(s.magnet and "ON" or "OFF")..(magnetWanted~=nil and "..." or "")); print("X: ALL STOP | R: reboot"); print(modeWanted~=nil and "Switching mode..." or (magnetNotice~="" and magnetNotice or modeNotice))
 end
 if rebootNotice~="" then print(rebootNotice) end
end
local timer=os.startTimer(0.05)
while true do
 local e,a,b,c=os.pullEvent()
 if e=="timer" and a==timer then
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
