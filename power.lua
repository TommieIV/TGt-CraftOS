-- TGt CraftOS POWER-001 v0.4.2
local cfg={low0=30,high0=90,low1=30,high1=90,auto=true,lights=true,main0=true,main1=true,gen0=false,gen1=false,tie=0,dam=false,autoTie=false,assistLow=30,assistLoad=500,assistDelay=5,donorReserve=15,assistGap=10,releaseGap=5,reverseDelay=5}
local path="power.cfg"
if fs.exists(path) then local f=fs.open(path,"r"); local d=textutils.unserialize(f.readAll()); f.close(); if type(d)=="table" then for k,v in pairs(cfg) do if type(d[k])==type(v) then cfg[k]=d[k] end end end end
local function save() local f=fs.open(path,"w"); f.write(textutils.serialize(cfg)); f.close() end
local gen={cfg.gen0,cfg.gen1}
local tie=not cfg.autoTie and (cfg.tie==1 or cfg.tie==2) and cfg.tie or 0
local function saveState() cfg.gen0=gen[1]; cfg.gen1=gen[2]; cfg.tie=tie; save() end
local banks,relays={},{}
for i=0,1 do banks[i+1]=assert(peripheral.wrap("modular_accumulator_"..(1-i)),"Missing bank "..i) end
for i=0,3 do relays[i+1]=assert(peripheral.wrap("redstone_relay_"..i),"Missing relay "..i) end
local function apply()
 local mask=0
 local function add(on,c) if on then mask=mask+c end end
 add(cfg.dam,colors.cyan); add(cfg.lights,colors.white); add(gen[1],colors.orange); add(gen[2],colors.red)
 add(cfg.main0,colors.lime); add(cfg.main1,colors.yellow)
 add(tie==1,colors.lightBlue); add(tie==2,colors.blue)
 rs.setBundledOutput("right",mask)
end
local data,flow={},{}
local fault=nil
local reboot=false
local previous,previousTime=nil,nil
local demandSince={}
local lastOff=0
local tieSince=nil
local deficitSince=nil
local stage="NORMAL"
local function autoTransfer()
 local t=os.epoch("utc")/1000
 for i=1,2 do local d=data[i]; local old=previous and previous[i]; d.net=old and previousTime and t>previousTime and (d.energy-old)/((t-previousTime)*20) or 0 end
 previous={data[1].energy,data[2].energy}; previousTime=t
 if not cfg.autoTie then demandSince={}; tieSince=nil; deficitSince=nil; stage="MANUAL TIE"; return end
 local function main(i) return (i==1 and cfg.main0) or (i==2 and cfg.main1) end
 local function low(i) return math.max(cfg.assistLow,cfg["low"..(i-1)]) end
 local function eligible(i)
  local d,donor=data[i],data[3-i]
  return main(i) and d.pct<=low(i) and donor.pct>cfg.donorReserve and donor.pct-d.pct>=cfg.assistGap
 end
 if tie~=0 then
  local i=tie
  if not main(i) or data[3-i].pct<=cfg.donorReserve or data[3-i].pct-data[i].pct<=cfg.releaseGap then
   tie=0; lastOff=t; tieSince=nil; deficitSince=nil
  end
 end
 if tie==0 and t-lastOff>=cfg.reverseDelay then
  for i=1,2 do if eligible(i) then tie=i; tieSince=t; deficitSince=nil; break end end
 end
 if tie~=0 then
  tieSince=tieSince or t
  local net=data[1].net+data[2].net
  if net<0 or data[tie].net<0 then deficitSince=deficitSince or t else deficitSince=nil end
  stage="BANK ASSIST"
 else tieSince=nil; deficitSince=nil; stage="NORMAL" end
end
local function autoGeneration()
 if not cfg.auto then return end
 local t=os.epoch("utc")/1000
 for i=1,2 do
  local low,high=cfg["low"..(i-1)],cfg["high"..(i-1)]
  if low>=high or data[i].pct>=high then gen[i]=false
  elseif cfg.autoTie and tie~=0 then
   local critical=data[i].pct<=math.min(low,1)
   local deficit=deficitSince and t-deficitSince>=cfg.assistDelay and tieSince and t-tieSince>=cfg.assistDelay
   if critical or deficit then gen[i]=true end
  elseif data[i].pct<=low then
   -- No eligible donor: generate rather than wait for a depleted bank.
   gen[i]=true
  end
 end
 if gen[1] or gen[2] then stage=tie~=0 and "ASSIST + GEN" or "GENERATION" end
end
local function poll()
 local nextData,nextFlow={},{}
 for i=1,2 do local e=banks[i].getEnergy(); local c=banks[i].getCapacity(); assert(c>0,"Invalid capacity"); nextData[i]={energy=e,capacity=c,pct=e/c*100} end
 for i=1,4 do nextFlow[i]={rate=relays[i].getThroughput(),powered=relays[i].isPowered()} end
 data,flow=nextData,nextFlow
 autoTransfer()
 autoGeneration()
 for i=1,2 do if data[i].pct>=100 then gen[i]=false end end
 if cfg.gen0~=gen[1] or cfg.gen1~=gen[2] or cfg.tie~=tie then saveState() end
 apply()
end
local function safePoll() local ok,e=pcall(poll); fault=not ok and tostring(e) or nil; if fault then gen={false,false}; tie=0; lastOff=os.epoch('utc')/1000; demandSince={}; previous=nil; tieSince=nil; deficitSince=nil; apply(); saveState() end end
local page,sel=1,1
local pages={"Overview","Generators","Distribution","Transfers","Settings"}
local function on(v) return v and "ON" or "OFF" end
local function rows()
 if page==1 then return {"Shop lights: "..on(cfg.lights),"Dam: "..(cfg.dam and "CLOSED" or "OPEN")}
 elseif page==2 then return {"Mode: "..(cfg.auto and "AUTO" or "MANUAL"),"Generator 1: "..on(gen[1]),"Generator 2: "..on(gen[2])}
 elseif page==3 then return {"Top main: "..on(cfg.main0),"Bottom main: "..on(cfg.main1)}
 elseif page==4 then return {"Isolate banks","Bottom > Top"..(tie==1 and " ACTIVE" or ""),"Top > Bottom"..(tie==2 and " ACTIVE" or "")}
 else return {"Top start: "..cfg.low0.."%","Top stop: "..cfg.high0.."%","Bottom start: "..cfg.low1.."%","Bottom stop: "..cfg.high1.."%"} end
end
local notice=""
local function activate()
 if page==1 then if sel==1 then cfg.lights=not cfg.lights else cfg.dam=not cfg.dam end
 elseif page==2 then if sel==1 then cfg.auto=not cfg.auto; gen={false,false} elseif not cfg.auto and not fault then gen[sel-1]=not gen[sel-1] else notice="Select MANUAL first" end
 elseif page==3 then if sel==1 then cfg.main0=not cfg.main0 else cfg.main1=not cfg.main1 end
 elseif page==4 then if fault then return end; cfg.autoTie=false; tie=0; apply(); sleep(0.1); tie=sel-1
 end
 saveState(); apply()
end
local function adjust(delta)
 if page~=5 then return end
 local k=({"low0","high0","low1","high1"})[sel]
 local v=math.max(0,math.min(100,math.floor((cfg[k]+delta*(cfg[k]<=1 and 0.01 or 1))*1000000+0.5)/1000000))
 local other=cfg[(sel%2==1 and "high" or "low")..(sel<=2 and 0 or 1)]
 if (sel%2==1 and v<other) or (sel%2==0 and v>other) then cfg[k]=v; save() end
end
local function percent(v) if v>0 and v<0.000001 then return "<0.000001%" end; return string.format(v<1 and "%.6f%%" or "%.2f%%",v) end
local editing=nil
local buffer=""
local function beginEdit(i) sel=i; editing=({"low0","high0","low1","high1"})[i]; buffer="" end
local function commitEdit() local v=tonumber(buffer); local other=cfg[(sel%2==1 and "high" or "low")..(sel<=2 and 0 or 1)]; if not v or v<0 or v>100 or not ((sel%2==1 and v<other) or (sel%2==0 and v>other)) then notice="Invalid threshold or range"; return end; cfg[editing]=v; save(); editing=nil; notice="Threshold saved" end
local hits={}
local function draw()
 local w,h=term.getSize()
 hits={}
 term.setBackgroundColor(colors.black); term.clear()
 local function put(x,y,width,str,fg,bg)
  if y<1 or y>h or x>w then return end
  width=math.min(width,w-x+1)
  if width<1 then return end
  term.setCursorPos(x,y); term.setTextColor(fg or colors.white); term.setBackgroundColor(bg or colors.gray)
  term.write(string.sub(tostring(str)..string.rep(" ",width),1,width))
 end
 local function card(x,y,width,height,title,body,fn,bg)
  bg=bg or colors.gray
  for j=0,height-1 do put(x,y+j,width,"",colors.white,bg) end
  put(x+1,y,width-2,title,colors.lightGray,bg)
  for j,v in ipairs(body) do if j<height then put(x+1,y+j,width-2,v,colors.white,bg) end end
  if fn then hits[#hits+1]={x=x,y=y,w=width,h=height,fn=fn} end
 end
 local function button(x,y,width,label,fn,bg)
  put(x,y,width,label,colors.white,bg or colors.gray)
  hits[#hits+1]={x=x,y=y,w=width,h=1,fn=fn}
 end
 local function act(i) return function() sel=i; activate() end end
 local function rate(i) return flow[i] and tostring(flow[i].rate) or "?" end
 local function bar(x,y,width,pct)
  local n=math.max(0,math.min(width,math.floor(width*pct/100+0.5)))
  put(x,y,width,"",colors.white,colors.lightGray)
  if n>0 then put(x,y,n,"",colors.white,pct<30 and colors.orange or colors.green) end
 end
 put(1,1,w,"TGt | POWER-001 v0.4.2  "..(cfg.auto and "AUTO" or "MANUAL"),colors.white,colors.red)
 local labels={"HOME","GEN","MAINS","TIES","SETUP"}
 for i=1,5 do local x=math.floor((i-1)*w/5)+1; local width=math.floor(i*w/5)-x+1; local p=i; button(x,2,width,labels[i],function() editing=nil; page=p; sel=1 end,page==i and colors.blue or colors.gray) end
 local a=math.floor((w-1)/2); local b=w-a-1; local right=a+2
 if page==1 then
  local total="Waiting for telemetry"
  if data[2] then total=string.format("%.2f / %.2f MFE  ",(data[1].energy+data[2].energy)/1e6,(data[1].capacity+data[2].capacity)/1e6)..percent((data[1].energy+data[2].energy)/(data[1].capacity+data[2].capacity)*100) end
  card(1,4,w,2,"TOTAL STORED ENERGY",{total})
  for i=1,2 do local x=i==1 and 1 or right; local width=i==1 and a or b; local d=data[i]
   card(x,6,width,6,i==1 and "TOP BANK" or "BOTTOM BANK",{d and percent(d.pct).." "..(d.pct<1 and tostring(d.energy).." FE" or string.format("%.2f MFE",d.energy/1e6)) or "No data","", "Gen: "..on(gen[i]),"Load: "..rate(i==1 and 4 or 3).." FE/t","Main: "..on(i==1 and cfg.main0 or i==2 and cfg.main1)})
   if d then bar(x+1,8,width-2,d.pct) end
  end
  card(1,13,w,2,"TRANSFER | "..stage,{tie==0 and "ISOLATED" or (tie==1 and "BOTTOM > TOP" or "TOP > BOTTOM")})
  button(1,15,a," LIGHTS "..on(cfg.lights),act(1),cfg.lights and colors.green or colors.gray)
  button(1,16,a," DAM "..(cfg.dam and "CLOSED" or "OPEN"),act(2),cfg.dam and colors.cyan or colors.gray)
 elseif page==2 then
  card(1,4,w,2,"GENERATION MODE",{cfg.auto and "AUTO - click for manual" or "MANUAL - click for auto"},act(1),colors.blue)
  for i=1,2 do local x=i==1 and 1 or right; local width=i==1 and a or b; local k=i-1
   card(x,7,width,5,"GENERATOR "..i,{on(gen[i]),"Start: "..cfg["low"..k].."%","Stop: "..cfg["high"..k].."%",cfg.auto and "Auto controlled" or "Click to toggle"},act(i+1),gen[i] and colors.green or colors.gray)
  end
 elseif page==3 then
  for i=1,2 do local x=i==1 and 1 or right; local width=i==1 and a or b; local f=flow[i==1 and 4 or 3]; local enabled=i==1 and cfg.main0 or i==2 and cfg.main1
   card(x,4,width,5,i==1 and "TOP MAIN" or "BOTTOM MAIN",{on(enabled),rate(i==1 and 4 or 3).." FE/t","Signal: "..(f and on(f.powered) or "?"),"Click to toggle"},act(i),enabled and colors.green or colors.gray)
  end
 elseif page==4 then
  card(1,4,w,2,"ISOLATE BANKS",{tie==0 and "ACTIVE" or "Click to isolate"},act(1),tie==0 and colors.green or colors.gray)
  card(1,7,a,4,"BOTTOM > TOP",{rate(1).." FE/t",tie==1 and "ACTIVE" or "OFF","Click to enable"},act(2),tie==1 and colors.green or colors.gray)
  card(right,7,b,4,"TOP > BOTTOM",{rate(2).." FE/t",tie==2 and "ACTIVE" or "OFF","Click to enable"},act(3),tie==2 and colors.green or colors.gray)
  button(1,12,w,cfg.autoTie and "AUTO TIE ON" or "AUTO TIE OFF",function() cfg.autoTie=not cfg.autoTie; tie=0; lastOff=os.epoch("utc")/1000; demandSince={}; apply(); saveState() end,cfg.autoTie and colors.green or colors.gray)
 else
  for i,v in ipairs(rows()) do local y=1+i*3; local j=i
   card(1,y,w-8,2,v,{editing and sel==i and ("Enter %: "..buffer.."_") or "Click to type percentage"},function() beginEdit(j) end)
   button(w-6,y,3," - ",function() editing=nil; sel=j; adjust(-1) end)
   button(w-2,y,3," + ",function() editing=nil; sel=j; adjust(1) end)
  end
 end
 if page~=5 then button(right,15,b," STOP GEN / TIES",function() cfg.auto=false; cfg.autoTie=false; gen={false,false}; tie=0; saveState(); apply(); notice="Generation stopped" end,colors.red) end
 put(1,h-2,w,fault and ("FAULT: "..fault) or notice,fault and colors.red or colors.yellow,colors.black)
 put(1,h-1,w,"Click cards | Tab pages | X stop",colors.lightGray,colors.black)
 put(1,h,w,editing and "Enter save | C cancel | Backspace" or "Q exit | Settings: click to type",colors.lightGray,colors.black)
end
rs.setBundledOutput("right",cfg.dam and colors.cyan or 0); safePoll()
local function controller()
 while true do safePoll(); sleep(0.5) end
end
local function ui()
 while true do
  draw()
  local timer=os.startTimer(0.25)
  local e,a,b,c=os.pullEventRaw()
  os.cancelTimer(timer)
  if e=="terminate" or (e=="key" and a==keys.q) then return
  elseif e=="mouse_click" and a==1 then
   notice=""
   for _,hit in ipairs(hits) do if b>=hit.x and b<hit.x+hit.w and c>=hit.y and c<hit.y+hit.h then hit.fn(); break end end
  elseif e=="char" and editing then
   if a:match("^[0-9.]$") and #buffer<12 then buffer=buffer..a end
  elseif e=="paste" and editing then
   if a:match("^[0-9.]+$") and #a<=12 then buffer=a end
  elseif e=="key" then
   notice=""
   if editing and a==keys.enter then commitEdit()
   elseif editing and a==keys.backspace then buffer=buffer:sub(1,-2)
   elseif editing and a==keys.c then editing=nil
   elseif editing and a~=keys.x and a~=keys.tab then
   else
   editing=nil
   if a==keys.tab then page=page%#pages+1; sel=1
   elseif a==keys.up then sel=(sel-2)%#rows()+1
   elseif a==keys.down then sel=sel%#rows()+1
   elseif a==keys.enter then if page==5 then beginEdit(sel) else activate() end
   elseif a==keys.left then adjust(-1)
   elseif a==keys.right then adjust(1)
   elseif a==keys.x then cfg.auto=false; cfg.autoTie=false; gen={false,false}; tie=0; saveState(); apply(); notice="Generation and ties stopped" end
   end
  end
 end
end
local protocol="tgt.craftos.v1"
local function network()
 if peripheral.getType("top")~="modem" or not peripheral.call("top","isWireless") then notice="No wireless modem on top"; while true do sleep(5) end end
 rednet.open("top")
 while true do
  local _,sender,m,proto=os.pullEventRaw("rednet_message")
  if proto==protocol and type(m)=="table" and m.v==1 then
   if m.kind=="command" and m.node=="POWER-001" then
    local a=m.action
    local ok,reason=true,nil
    if a=="lights_on" or a=="lights_off" then cfg.lights=a=="lights_on"
    elseif a=="dam_close" or a=="dam_open" then cfg.dam=a=="dam_close"
    elseif a=="top_main_on" or a=="top_main_off" then cfg.main0=a=="top_main_on"
    elseif a=="bottom_main_on" or a=="bottom_main_off" then cfg.main1=a=="bottom_main_on"
    elseif a=="manual" then cfg.auto=false
    elseif a=="auto" then cfg.auto=true
    elseif a=="top_gen_on" or a=="top_gen_off" or a=="bottom_gen_on" or a=="bottom_gen_off" then
     local i=a:sub(1,3)=="top" and 1 or 2
     local enable=a:sub(-3)=="_on"
     if cfg.auto then ok=false; reason="Select MANUAL first"
     elseif enable and (fault or not data[i] or data[i].pct>=100) then ok=false; reason="Fault or bank full"
     else gen[i]=enable end
    elseif a=="reboot" then reboot=true
    elseif a=="tie_auto" then cfg.autoTie=true; tie=0; lastOff=os.epoch("utc")/1000; demandSince={}
    elseif a=="tie_off" or a=="tie_bt" or a=="tie_tb" then
     cfg.autoTie=false
     if fault and a~="tie_off" then ok=false; reason="Power fault"
     else tie=0; apply(); sleep(0.1); if not fault then tie=a=="tie_bt" and 1 or a=="tie_tb" and 2 or 0 end end
    else ok=false; reason="Unsupported action" end
    if ok then apply(); saveState(); notice="Remote: "..a end
    rednet.send(sender,{v=1,kind="ack",node="POWER-001",request=m.request,ok=ok,reason=reason,lights=cfg.lights,dam=cfg.dam,main0=cfg.main0,main1=cfg.main1,gen=gen,tie=tie,autoTie=cfg.autoTie,mode=cfg.auto and "AUTO" or "MANUAL"},protocol)
   if reboot then return end
   elseif m.kind=="discover" then
    rednet.send(sender,{v=1,kind="status",node="POWER-001",device="power",version="0.4.2",mode=cfg.auto and "AUTO" or "MANUAL",banks=data,flow=flow,gen=gen,tie=tie,autoTie=cfg.autoTie,stage=stage,lights=cfg.lights,dam=cfg.dam,main0=cfg.main0,main1=cfg.main1,fault=fault,settings=cfg},protocol)
   end
  end
 end
end
local ok,err=pcall(parallel.waitForAny,controller,ui,network)
if ok then saveState() else cfg.auto=false; cfg.autoTie=false; gen={false,false}; tie=0; saveState() end
 gen={false,false}; tie=0; apply(); term.setBackgroundColor(colors.black); term.clear(); term.setCursorPos(1,1)
if not ok then printError(err) elseif reboot then sleep(0.2); os.reboot() end
