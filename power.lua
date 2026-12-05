-- TGt CraftOS POWER-001 v0.1
local cfg={low0=30,high0=90,low1=30,high1=90,auto=true,lights=true,main0=true,main1=true}
local path="power.cfg"
if fs.exists(path) then local f=fs.open(path,"r"); local d=textutils.unserialize(f.readAll()); f.close(); if type(d)=="table" then for k,v in pairs(cfg) do if type(d[k])==type(v) then cfg[k]=d[k] end end end end
local function save() local f=fs.open(path,"w"); f.write(textutils.serialize(cfg)); f.close() end
local gen={false,false}
local tie=0
local banks,relays={},{}
for i=0,1 do banks[i+1]=assert(peripheral.wrap("modular_accumulator_"..i),"Missing bank "..i) end
for i=0,3 do relays[i+1]=assert(peripheral.wrap("redstone_relay_"..i),"Missing relay "..i) end
local function apply()
 local mask=0
 local function add(on,c) if on then mask=mask+c end end
 add(cfg.lights,colors.white); add(gen[1],colors.orange); add(gen[2],colors.red)
 add(cfg.main0,colors.lime); add(cfg.main1,colors.yellow)
 add(tie==1,colors.lightBlue); add(tie==2,colors.blue)
 rs.setBundledOutput("right",mask)
end
local data,flow={},{}
local fault=nil
local function poll()
 local nextData,nextFlow={},{}
 for i=1,2 do local e=banks[i].getEnergy(); local c=banks[i].getCapacity(); assert(c>0,"Invalid capacity"); nextData[i]={energy=e,capacity=c,pct=e/c*100} end
 for i=1,4 do nextFlow[i]={rate=relays[i].getThroughput(),powered=relays[i].isPowered()} end
 data,flow=nextData,nextFlow
 if cfg.auto then for i=1,2 do local low=cfg["low"..(i-1)]; local high=cfg["high"..(i-1)]; if low>=high then gen[i]=false elseif data[i].pct<=low then gen[i]=true elseif data[i].pct>=high then gen[i]=false end end end
 for i=1,2 do if data[i].pct>=100 then gen[i]=false end end
 apply()
end
local function safePoll() local ok,e=pcall(poll); fault=not ok and tostring(e) or nil; if fault then gen={false,false}; tie=0; apply() end end
local page,sel=1,1
local pages={"Overview","Generators","Distribution","Transfers","Settings"}
local function on(v) return v and "ON" or "OFF" end
local function rows()
 if page==1 then return {"Shop lights: "..on(cfg.lights)}
 elseif page==2 then return {"Mode: "..(cfg.auto and "AUTO" or "MANUAL"),"Generator 1: "..on(gen[1]),"Generator 2: "..on(gen[2])}
 elseif page==3 then return {"Top main: "..on(cfg.main0),"Bottom main: "..on(cfg.main1)}
 elseif page==4 then return {"Isolate banks","Bottom > Top"..(tie==1 and " ACTIVE" or ""),"Top > Bottom"..(tie==2 and " ACTIVE" or "")}
 else return {"Top start: "..cfg.low0.."%","Top stop: "..cfg.high0.."%","Bottom start: "..cfg.low1.."%","Bottom stop: "..cfg.high1.."%"} end
end
local notice=""
local function activate()
 if page==1 then cfg.lights=not cfg.lights
 elseif page==2 then if sel==1 then cfg.auto=not cfg.auto; gen={false,false} elseif not cfg.auto and not fault then gen[sel-1]=not gen[sel-1] else notice="Select MANUAL first" end
 elseif page==3 then if sel==1 then cfg.main0=not cfg.main0 else cfg.main1=not cfg.main1 end
 elseif page==4 then if fault then return end; tie=0; apply(); sleep(0.1); tie=sel-1
 end
 save(); apply()
end
local function adjust(delta)
 if page~=5 then return end
 local k=({"low0","high0","low1","high1"})[sel]
 local v=math.max(0,math.min(100,cfg[k]+delta))
 local other=cfg[(sel%2==1 and "high" or "low")..(sel<=2 and 0 or 1)]
 if (sel%2==1 and v<other) or (sel%2==0 and v>other) then cfg[k]=v; save() end
end
local function draw()
 local w,h=term.getSize()
 term.setBackgroundColor(colors.black); term.clear()
 local function line(y,s,c) if y<=h then term.setCursorPos(1,y); term.setTextColor(c or colors.white); term.write(tostring(s):sub(1,w)) end end
 line(1,"TGt CraftOS | POWER-001 v0.1",colors.red)
 line(2,pages[page].." | "..(cfg.auto and "AUTO" or "MANUAL"),colors.cyan)
 for i=1,2 do local b=data[i]; if b then line(i+3,string.format("%s %.2f%%  %.2f/%.2f MFE",i==1 and "TOP" or "BOTTOM",b.pct,b.energy/1e6,b.capacity/1e6)) end end
 if flow[4] then line(6,"Main Top: "..flow[4].rate.." Bottom: "..flow[3].rate.." FE/t"); line(7,"Tie B>T: "..flow[1].rate.." T>B: "..flow[2].rate.." FE/t") end
 line(8,"Gen 1: "..on(gen[1]).." | Gen 2: "..on(gen[2]))
 if data[2] then line(9,string.format("Total: %.2f%%",(data[1].energy+data[2].energy)/(data[1].capacity+data[2].capacity)*100)) end
 for i,v in ipairs(rows()) do line(10+i,(sel==i and "> " or "  ")..v,sel==i and colors.yellow or colors.white) end
 line(h-3,fault and ("FAULT: "..fault) or notice,fault and colors.red or colors.yellow)
 line(h-2,"Tab page | Up/Down select")
 line(h-1,"Enter toggle | Left/Right adjust")
 line(h,"X stop generation | Q exit")
end
apply(); safePoll()
local timer=os.startTimer(0.5)
while true do
 draw()
 local e,a=os.pullEventRaw()
 if e=="terminate" or (e=="key" and a==keys.q) then break
 elseif e=="timer" and a==timer then safePoll(); timer=os.startTimer(0.5)
 elseif e=="key" then
  notice=""
  if a==keys.tab then page=page%#pages+1; sel=1
  elseif a==keys.up then sel=(sel-2)%#rows()+1
  elseif a==keys.down then sel=sel%#rows()+1
  elseif a==keys.enter then activate(); safePoll(); os.cancelTimer(timer); timer=os.startTimer(0.5)
  elseif a==keys.left then adjust(-1)
  elseif a==keys.right then adjust(1)
  elseif a==keys.x then cfg.auto=false; gen={false,false}; tie=0; save(); apply(); notice="Generation and ties stopped" end
 end
end
cfg.auto=false; save(); gen={false,false}; tie=0; apply(); term.clear(); term.setCursorPos(1,1)
