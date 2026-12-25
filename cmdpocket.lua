-- TGt CraftOS Command Pocket v0.1.2
local VERSION,PROTO,PATH="0.1.2","tgt.command.v1",".cmdpocket.cfg"
local args={...}
local function loadConfig()
 for _,p in ipairs({PATH,PATH..".bak"}) do
  local f=fs.open(p,"r")
  if f then
   local d=textutils.unserialize(f.readAll());f.close()
   if type(d)=="table" and type(d.host)=="number" and d.host>=0 and d.host%1==0 and type(d.secret)=="string" and #d.secret>=6 then return d end
  end
 end
end
local function save(cfg)
 local f=assert(fs.open(PATH..".tmp","w"));f.write(textutils.serialize(cfg));f.close()
 if fs.exists(PATH) then if fs.exists(PATH..".bak") then fs.delete(PATH..".bak") end;fs.move(PATH,PATH..".bak") end
 fs.move(PATH..".tmp",PATH)
end
local cfg=loadConfig()
local requested=tonumber(args[1])
if not cfg or args[1]=="setup" then
 term.clear();term.setCursorPos(1,1);print("TGt | Command Pocket setup")
 local default=requested or (cfg and cfg.host or 7);local host,secret
 repeat
  write("Host computer # ["..default.."]: ");local input=read()
  host=input=="" and default or tonumber(input)
 until host and host>=0 and host%1==0
 repeat
  write("Host passphrase: ");secret=read("*")
 until #secret>=6 and #secret<=128
 cfg={host=host,secret=secret};save(cfg)
end
if requested and requested~=cfg.host then
 print("Pocket is paired to #"..cfg.host)
 print("Run cmdpocket setup to change it");sleep(3);return
end
local opened=false
for _,n in ipairs(peripheral.getNames()) do
 if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then rednet.open(n);opened=true end
end
assert(opened,"Wireless modem required")
local st,seen,timer
local page="quick"
local radius,chunks=32,0
local seq,offset=0,0
local pending,confirm
local notice="Finding host #"..cfg.host
local result={"No commands run yet"}
local raw=""
local hits={}
local function now() return os.epoch("utc") end
local function online() return st and now()-seen<=6500 end
local function poll()
 if timer then os.cancelTimer(timer) end
 rednet.send(cfg.host,{v=1,kind="discover"},PROTO)
 timer=os.startTimer(1)
end
local function change(p) page=p;confirm=nil;offset=0 end
local function submit(action,label,extra,needsConfirm)
 if pending then notice="Waiting for command";return end
 if not online() then notice="Command host offline";return end
 if st.version~=VERSION and st.version~="0.1.1" then notice="Update both command apps";return end
 if action=="reboot" and st.version~=VERSION then notice="Update command host first";return end
 if action=="raw" and not st.raw then notice="Raw console disabled";return end
 extra=extra or {}
 local key=action..":"..tostring(extra.radius or "")..":"..tostring(extra.command or "")
 if needsConfirm and (not confirm or confirm.key~=key or now()>confirm.untilAt) then
  confirm={key=key,action=action,untilAt=now()+(action=="raw" and 60000 or 12000)}
  notice="Confirm: "..label;return
 end
 confirm=nil;seq=seq+1
 local request=os.getComputerID()..":"..now()..":"..seq
 local m={v=1,kind="command",action=action,secret=cfg.secret,request=request,confirm=true}
 for k,v in pairs(extra) do m[k]=v end
 if rednet.send(cfg.host,m,PROTO) then pending={request=request,at=now(),action=action};notice=action=="clear_hand" and "Arming clear hand..." or "Running: "..label
 else notice="Send failed" end
end
local function editRaw()
 if pending then notice="Waiting for command";return end
 if not online() or not st.raw then notice="Raw console disabled/offline";return end
 confirm=nil;term.setBackgroundColor(colors.black);term.setTextColor(colors.white);term.clear();term.setCursorPos(1,1)
 print("Runs as "..st.player.." at their location.")
 print("Type command (optional /).")
 print("Empty = cancel")
 write("> ");raw=read()
 if #raw>2000 or raw:find("[%c]") then raw="";notice="Invalid command" else notice=raw=="" and "Cancelled" or "Review then press RUN" end
 poll();offset=0
end
local function draw()
 local w,h=term.getSize();local half=math.floor(w/2)
 term.setBackgroundColor(colors.black);term.clear();hits={}
 local function put(x,y,width,label,fg,bg)
  if y<1 or y>h or width<1 then return end
  term.setCursorPos(x,y);term.setTextColor(fg or colors.white);term.setBackgroundColor(bg or colors.black)
  term.write((tostring(label)..string.rep(" ",width)):sub(1,width))
 end
 local function btn(x,y,width,label,fn,bg)
  put(x,y,width,label,colors.white,bg or colors.gray)
  hits[#hits+1]={x=x,y=y,w=width,fn=fn}
 end
 local function action(x,y,width,label,id,extra,confirmNeeded,bg)
  local armed=confirm and confirm.action==id
  btn(x,y,width,armed and ("CONFIRM "..label) or label,function() submit(id,label,extra,confirmNeeded) end,armed and colors.red or bg)
 end
 local function linesAt(lines,y,count)
  local rows={}
  for _,line in ipairs(lines) do
   local str=tostring(line):gsub("[%c]"," ")
   if str=="" then rows[#rows+1]="" end
   for i=1,#str,w do rows[#rows+1]=str:sub(i,i+w-1) end
  end
  offset=math.max(0,math.min(offset,math.max(0,#rows-count)))
  for i=1,count do put(1,y+i-1,w,rows[offset+i] or "",colors.white) end
 end
 put(1,1,w," TGt | COMMAND "..VERSION,colors.white,colors.red)
 put(1,2,w," #"..cfg.host.." "..(online() and "ONLINE" or "OFFLINE"),colors.white,online() and colors.green or colors.gray)
 put(1,3,w," Player: "..(st and st.player or "?"),colors.lightGray)
 local tabs={{"QUICK","quick"},{"CHUNK","chunk"},{"RAW","raw"},{"LOG","log"}}
 for i,t in ipairs(tabs) do
  local x=math.floor((i-1)*w/4)+1;local width=math.floor(i*w/4)-x+1
  btn(x,4,width,t[1],function() change(t[2]) end,page==t[2] and colors.blue or colors.gray)
 end
 if page=="quick" then
  action(1,6,half," DAY","day",nil,false,colors.green)
  action(half+1,6,w-half," NIGHT","night",nil,false,colors.blue)
  action(1,8,w," CLEAR WEATHER","clear_weather",nil,false,colors.cyan)
  action(1,10,w," CLEAR HAND (5s)","clear_hand",nil,true,colors.orange)
  put(1,11,w," Switch item after confirm",colors.lightGray)
  btn(1,13,half," Radius -",function() radius=math.max(4,radius-8);confirm=nil end)
  btn(half+1,13,w-half," Radius +",function() radius=math.min(64,radius+8);confirm=nil end)
  put(1,12,w," Mob radius: "..radius.." blocks",colors.lightGray)
  action(1,15,w," CLEAR SPIDERS","spiders",{radius=radius},true,colors.orange)
  action(1,16,w," CLEAR HOSTILES","hostiles",{radius=radius},true,colors.orange)
 elseif page=="chunk" then
  put(1,6,w," At your current position",colors.lightGray)
  put(1,7,w," Area: "..(chunks*2+1).."x"..(chunks*2+1).." chunks ("..((chunks*2+1)^2)..")")
  btn(1,8,half," Radius -",function() chunks=math.max(0,chunks-1);confirm=nil end)
  btn(half+1,8,w-half," Radius +",function() chunks=math.min(3,chunks+1);confirm=nil end)
  action(1,10,w," FORCE LOAD AREA","chunk_add",{radius=chunks},true,colors.green)
  action(1,12,w," REMOVE AREA LOAD","chunk_remove",{radius=chunks},true,colors.orange)
  action(1,14,w," CHECK THIS CHUNK","chunk_query",nil,false,colors.blue)
  action(1,16,w," LIST FORCED CHUNKS","chunk_list",nil,false,colors.blue)
 elseif page=="raw" then
  if not (st and st.raw) then
   put(1,6,w," Raw console disabled",colors.orange)
   put(1,7,w," Enable at host setup",colors.lightGray)
  else
   btn(1,6,w," ENTER COMMAND >",editRaw,colors.blue)
   linesAt({raw=="" and "(No command)" or raw},7,math.max(1,h-12))
   if raw~="" then action(1,h-4,w," RUN COMMAND","raw",{command=raw},true,colors.orange) end
  end
 else linesAt(result,6,math.max(1,h-8)) end
 local footer=notice
 if pending and pending.countdown then
  local left=math.max(0,math.ceil((pending.countdown-now())/1000))
  footer=left>0 and ("Close Pocket! "..left.." seconds") or "Waiting for result..."
 end
 put(1,h-2,w,footer,colors.yellow)
 put(1,h-1,w,pending and " Waiting for host..." or (page=="log" or page=="raw") and " Up/Down: scroll" or " Orange: confirm twice",colors.lightGray)
 btn(1,h,half," < BACK (Q)",function() page="exit" end)
 action(half+1,h,w-half," REBOOT","reboot",nil,true,colors.orange)
end
poll()
while page~="exit" do
 draw()
 local e,a,b,c=os.pullEvent()
 if e=="timer" and a==timer then
  poll()
  if pending and now()-pending.at>60000 then pending=nil;notice="No reply; not retried";result={"Command outcome unknown. Check in game before trying again."};change("log") end
  if confirm and now()>confirm.untilAt then confirm=nil;notice="Confirmation expired" end
 elseif e=="rednet_message" and a==cfg.host and c==PROTO and type(b)=="table" and b.v==1 then
  if b.kind=="status" and type(b.player)=="string" then st=b;seen=now();if notice:match("^Finding host") then notice="Connected" end
  elseif b.kind=="scheduled" and pending and pending.action=="clear_hand" and b.request==pending.request then
   pending.countdown=now()+5000;notice="Close Pocket and switch"
  elseif b.kind=="result" and pending and b.request==pending.request then
   pending=nil;notice=b.ok and "Success" or "Failed / check log"
   result=type(b.lines)=="table" and b.lines or {"No output"};change("log")
  end
 elseif e=="mouse_click" and a==1 then
  for _,hit in ipairs(hits) do if c==hit.y and b>=hit.x and b<hit.x+hit.w then hit.fn();break end end
 elseif e=="mouse_scroll" and (page=="raw" or page=="log") then offset=math.max(0,offset+a)
 elseif e=="key" and not b then
  if a==keys.q then page="exit"
  elseif a==keys.r then submit("reboot","REBOOT",nil,true)
  elseif a==keys.tab then local nextPage={quick="chunk",chunk="raw",raw="log",log="quick"};change(nextPage[page])
  elseif (page=="raw" or page=="log") and a==keys.up then offset=math.max(0,offset-1)
  elseif (page=="raw" or page=="log") and a==keys.down then offset=offset+1 end
 end
end
if timer then os.cancelTimer(timer) end
term.setBackgroundColor(colors.black);term.setTextColor(colors.white);term.clear();term.setCursorPos(1,1)
