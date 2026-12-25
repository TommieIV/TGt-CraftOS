-- TGt CraftOS Command Host v0.1.2 (command computer)
local VERSION,PROTO,PATH="0.1.2","tgt.command.v1",".cmdhost.cfg"
local args={...}
assert(commands and commands.exec,"Run on an enabled Command Computer")
local function loadConfig()
 for _,p in ipairs({PATH,PATH..".bak"}) do
  local f=fs.open(p,"r")
  if f then
   local d=textutils.unserialize(f.readAll()); f.close()
   if type(d)=="table" and type(d.player)=="string" and d.player:match("^[%w_]+$") and #d.player<=16
    and type(d.pocket)=="number" and d.pocket>=0 and d.pocket%1==0 and type(d.secret)=="string" and #d.secret>=6 then return d end
  end
 end
end
local function save(cfg)
 local f=assert(fs.open(PATH..".tmp","w")); f.write(textutils.serialize(cfg)); f.close()
 if fs.exists(PATH) then if fs.exists(PATH..".bak") then fs.delete(PATH..".bak") end; fs.move(PATH,PATH..".bak") end
 fs.move(PATH..".tmp",PATH)
end
local cfg=loadConfig()
if not cfg or args[1]=="setup" then
 term.clear();term.setCursorPos(1,1);print("TGt Command Host setup")
 local player,pocket,secret
 repeat
  write("Minecraft username"..(cfg and " ["..cfg.player.."]" or "")..": ");player=read()
  if player=="" and cfg then player=cfg.player end
 until player:match("^[%w_]+$") and #player<=16
 repeat
  write("Authorized Pocket ID ["..(cfg and cfg.pocket or 4).."]: ");local s=read()
  pocket=s=="" and (cfg and cfg.pocket or 4) or tonumber(s)
 until pocket and pocket>=0 and pocket%1==0
 repeat
  write("Passphrase (6+ chars): ");secret=read("*")
  if secret=="" and cfg then secret=cfg.secret end
 until #secret>=6 and #secret<=128
 write("Enable raw command console? [y/N]: ");local raw=read():lower()=="y"
 cfg={player=player,pocket=pocket,secret=secret,raw=raw};save(cfg)
end
local opened=false
for _,n in ipairs(peripheral.getNames()) do
 if peripheral.getType(n)=="modem" and peripheral.call(n,"isWireless") then rednet.open(n);opened=true end
end
assert(opened,"Wireless modem required")
local target="@a[name="..cfg.player..",limit=1]"
local prefix="execute as "..target.." at @s run "
local hostile={"blaze","bogged","breeze","cave_spider","creeper","drowned","elder_guardian","endermite","evoker","ghast","guardian","hoglin","husk","magma_cube","phantom","piglin_brute","pillager","ravager","shulker","silverfish","skeleton","slime","spider","stray","vex","vindicator","warden","witch","wither_skeleton","zoglin","zombie","zombie_villager"}
local function whole(v,lo,hi) return type(v)=="number" and v>=lo and v<=hi and v%1==0 end
local function run(cmd)
 local called,ok,lines,count=pcall(commands.exec,cmd)
 if not called then return false,{tostring(ok)} end
 local result={}
 if type(lines)=="table" then
  for i=1,math.min(#lines,24) do result[#result+1]=tostring(lines[i]):sub(1,400) end
 end
 if #result==0 then result[1]=ok and "Command completed" or "Command failed or no target" end
 return ok==true,result,count
end
local function perform(m)
 local a=m.action
 if a=="day" then return run("time set day")
 elseif a=="night" then return run("time set night")
 elseif a=="clear_weather" then return run("weather clear")
 elseif a=="raw" then
  if not cfg.raw then return false,{"Raw console disabled on host"} end
  if type(m.command)~="string" or #m.command>2000 or m.command:find("[%c]") then return false,{"Invalid command"} end
  if not run("execute if entity "..target) then return false,{"Player not online: "..cfg.player} end
  local cmd=m.command:gsub("^%s*/",""):match("^%s*(.-)%s*$")
  if cmd=="" then return false,{"Empty command"} end
  return run(prefix..cmd)
 elseif a~="clear_hand" and a~="spiders" and a~="hostiles" and a~="chunk_add" and a~="chunk_remove" and a~="chunk_query" and a~="chunk_list" then
  return false,{"Unknown action"}
 end
 if not run("execute if entity "..target) then return false,{"Player not online: "..cfg.player} end
 if a=="clear_hand" then
  -- The checks and removal are one Minecraft command. No check/replace race.
  local guard=prefix.."execute if items entity @s weapon.mainhand *"..
   " unless items entity @s weapon.mainhand computercraft:pocket_computer_normal"..
   " unless items entity @s weapon.mainhand computercraft:pocket_computer_advanced"
  local ok,lines,count=run(guard.." run item replace entity @s weapon.mainhand with minecraft:air")
  if not ok then table.insert(lines,1,"Nothing cleared: Pocket protected, empty hand or command failed.") end
  return ok,lines,count
 elseif a=="chunk_query" then return run(prefix.."forceload query ~ ~")
 elseif a=="chunk_list" then return run(prefix.."forceload query")
 elseif a=="chunk_add" or a=="chunk_remove" then
  if not whole(m.radius,0,3) then return false,{"Chunk radius must be 0-3"} end
  local n=m.radius*16
  local area=n==0 and "~ ~" or ("~-"..n.." ~-"..n.." ~"..n.." ~"..n)
  return run(prefix.."forceload "..(a=="chunk_add" and "add " or "remove ")..area)
 elseif a=="spiders" or a=="hostiles" then
  if not whole(m.radius,4,64) then return false,{"Mob radius must be 4-64 blocks"} end
  local types=a=="spiders" and {"spider","cave_spider"} or hostile
  local done,failures={},{}
  for _,mob in ipairs(types) do
   local selector="@e[type=minecraft:"..mob..",distance=.."..m.radius.."]"
   local exists=run(prefix.."execute if entity "..selector)
   if exists then
    local ok,lines=run(prefix.."kill "..selector)
    if ok then done[#done+1]=mob else failures[#failures+1]=mob..": "..lines[1] end
   end
  end
  local lines={#done>0 and ("Cleared "..#done.." mob type(s): "..table.concat(done,", ")) or "No matching vanilla mobs cleared"}
  for _,line in ipairs(failures) do lines[#lines+1]=line end
  return #failures==0,lines
 end
end
local function status()
 return {v=1,kind="status",version=VERSION,player=cfg.player,raw=cfg.raw==true,node=string.format("COMMAND-%03d",os.getComputerID())}
end
local notice="Ready";local cache,order={},{}
local queued
local rebootRequested=false
local function draw()
 term.setBackgroundColor(colors.black);term.setTextColor(colors.white);term.clear();term.setCursorPos(1,1)
 print("TGt | COMMAND HOST "..VERSION);print("Computer #"..os.getComputerID())
 print("Player: "..cfg.player);print("Authorized Pocket #"..cfg.pocket)
 print("Raw console: "..(cfg.raw and "ON" or "OFF"));print("")
 print(notice);print("");print("Ctrl+T to stop; cmdhost setup to change")
end
local function remember(request,result)
 if not cache[request] then
  order[#order+1]=request
  if #order>64 then cache[table.remove(order,1)]=nil end
 end
 cache[request]=result
end
local function finish(id,m,ok,lines,count)
 local result={v=1,kind="result",request=m.request,ok=ok==true,lines=lines or {"No response"},count=count}
 remember(m.request,result)
 notice=(ok and "OK: " or "FAIL: ")..tostring(m.action):sub(1,60)
 rednet.send(id,result,PROTO);draw()
end
local function execute(id,m)
 local called,ok,lines,count=pcall(perform,m)
 if not called then lines={tostring(ok)};ok=false end
 finish(id,m,ok,lines,count)
 return ok
end
local function title(kind,message,color)
 run("title "..target.." "..kind.." "..textutils.serializeJSON({text=message,color=color,bold=kind=="title"}))
end
local function countDown()
 local q=queued
 if not q then return end
 if q.left>0 then
  title("title",tostring(q.left),"gold")
  notice="Clear hand in "..q.left.."s";draw()
  q.timer=os.startTimer(1);q.left=q.left-1
 else
  queued=nil
  local ok=execute(q.id,q.message)
  run("title "..target.." times 0 35 10")
  title("subtitle",ok and "Main-hand stack removed" or "Pocket protected / no item removed",ok and "green" or "yellow")
  title("title",ok and "CLEARED" or "NOT CLEARED",ok and "green" or "red")
 end
end
local function reply(id,m)
 if id~=cfg.pocket or m.secret~=cfg.secret then return end
 if type(m.request)~="string" or #m.request>96 or #m.request==0 then return end
 local cached=cache[m.request]
 if cached then rednet.send(id,cached,PROTO);return end
 if m.confirm~=true then return end
 if m.action=="reboot" then
  if queued then finish(id,m,false,{"Clear hand countdown active"});return end
  finish(id,m,true,{"Rebooting command host"});rebootRequested=true
 elseif m.action=="clear_hand" then
  if queued then
   finish(id,m,false,{"Clear hand already scheduled"});return
  end
  if not run("execute if entity "..target) then
   finish(id,m,false,{"Player not online: "..cfg.player});return
  end
  queued={id=id,message=m,left=5}
  local result={v=1,kind="scheduled",request=m.request,seconds=5}
  remember(m.request,result);rednet.send(id,result,PROTO)
  run("title "..target.." times 0 22 0")
  title("subtitle","Close Pocket and select item to clear","yellow")
  countDown()
 else execute(id,m) end
end
draw();rednet.broadcast(status(),PROTO)
local timer=os.startTimer(2)
while true do
 local e,a,b,c=os.pullEvent()
 if e=="timer" and queued and a==queued.timer then countDown()
 elseif e=="timer" and a==timer then rednet.broadcast(status(),PROTO);timer=os.startTimer(2)
 elseif e=="rednet_message" and c==PROTO and type(b)=="table" and b.v==1 then
  if b.kind=="discover" then rednet.send(a,status(),PROTO)
  elseif b.kind=="command" then reply(a,b); if rebootRequested then sleep(0.25); os.reboot() end end
 end
end
