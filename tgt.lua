-- TGt CraftOS package manager v0.1
local args={...}
local root="https://raw.githubusercontent.com/TommieIV/TGt-CraftOS/"
local dbpath=".tgt-packages"
local db={}
local function readTable(path)
 local f=fs.open(path,"r"); if not f then return {} end
 local d=textutils.unserialize(f.readAll()); f.close(); return type(d)=="table" and d or {}
end
db=readTable(dbpath)
local function save()
 local f=assert(fs.open(dbpath,"w")); f.write(textutils.serialize(db)); f.close()
end
local function fetch(url)
 local h,err=http.get(url,nil,true); assert(h,err or "Download failed")
 local s=h.readAll(); h.close(); return s
end
local function write(path,s)
 local f=assert(fs.open(path,"w")); f.write(s); f.close()
end
local function catalog()
 local s=fetch(root.."main/packages.txt?t="..os.epoch("utc"))
 return assert(textutils.unserialize(s),"Invalid package catalog")
end
local function valid(n) return type(n)=="string" and n:match("^[a-z][a-z0-9_-]*$") end
local function install(n,p)
 assert(valid(n) and type(p)=="table","Unknown package")
 assert(type(p.commit)=="string" and #p.commit==40 and p.commit:match("^%x+$"),"Invalid release commit")
 assert(p.file==n..".lua","Invalid package path")
 if db[n] and db[n].version==p.version and fs.exists(n) then print(n.." already current"); return end
 local s=fetch(root..p.commit.."/"..p.file)
 assert(load(s,"@"..n,"t",{}),"Downloaded program has invalid Lua")
 local tmp=".tgt-"..n..".tmp"; local bak=".tgt-"..n..".bak"
 write(tmp,s)
 if fs.exists(n) then
  if fs.exists(bak) then fs.delete(bak) end
  fs.move(n,bak)
 end
 local ok,err=pcall(fs.move,tmp,n)
 if not ok then if fs.exists(bak) and not fs.exists(n) then fs.copy(bak,n) end; error(err) end
 db[n]={version=p.version,previous=db[n] and db[n].version or "untracked"}
 save(); print(n.." installed: "..p.version)
end
local function main()
 local cmd,n=args[1],args[2]
 if cmd=="list" then for k,p in pairs(catalog()) do print(k.."  "..p.version) end
 elseif cmd=="status" then for k,p in pairs(db) do print(k.."  "..p.version..(fs.exists(k) and "" or " (missing)")) end
 elseif cmd=="install" or cmd=="update" then
  local c=catalog()
  if n then assert(c[n],"Unknown package"); install(n,c[n])
  elseif cmd=="update" then for k in pairs(db) do if c[k] then install(k,c[k]) end end
  else error("Usage: tgt install NAME") end
 elseif cmd=="rollback" then
  assert(valid(n) and db[n],"Unknown installed package")
  local bak=".tgt-"..n..".bak"; assert(fs.exists(bak),"No backup")
  if fs.exists(n) then fs.delete(n) end; fs.copy(bak,n)
  db[n].version=db[n].previous or "untracked"; save(); print("Restored "..n)
 elseif cmd=="remove" then
  assert(valid(n) and db[n],"Unknown installed package")
  if fs.exists(n) then fs.delete(n) end; db[n]=nil; save(); print("Removed "..n.." (settings kept)")
 elseif cmd=="self-update" then
  local s=fetch(root.."main/tgt.lua?t="..os.epoch("utc")); assert(load(s,"@tgt","t",{}),"Invalid installer")
  write(".tgt-self.tmp",s); if fs.exists(".tgt-self.bak") then fs.delete(".tgt-self.bak") end
  if fs.exists("tgt") then fs.move("tgt",".tgt-self.bak") end
  local ok,err=pcall(fs.move,".tgt-self.tmp","tgt"); if not ok then if fs.exists(".tgt-self.bak") then fs.copy(".tgt-self.bak","tgt") end; error(err) end
  print("Installer updated")
 else print("TGt CraftOS Package Manager v0.1"); print("list | status | install NAME"); print("update [NAME] | rollback NAME"); print("remove NAME | self-update") end
end
local ok,err=pcall(main); if not ok then printError(tostring(err)) end
