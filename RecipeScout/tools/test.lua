-- offline test with a mocked client. Run from the session folder: lua5.1 tools/test.lua
local function auto() local t={} return setmetatable(t,{__index=function(s,k) if k=="GetXY" then return nil end return function() return auto() end end,__call=function() return auto() end}) end
local frames={}
local function frame() local o={shown=true,scripts={}}
  local m={SetScript=function(s,k,fn) s.scripts[k]=fn end,Show=function(s) s.shown=true end,Hide=function(s) s.shown=false end,
   IsShown=function(s) return s.shown end,SetShown=function(s,v) s.shown=v end,SetText=function(s,t) s.text=t end,GetText=function(s) return s.text end,
   GetScript=function(s,k) return s.scripts[k] end,EnableMouseWheel=function(s,v) s.wheel=v end,IsVisible=function(s) return s.shown end,IsMouseMotionFocus=function(s) return s.focus or false end,IsMouseOver=function(s) return s.focus or false end,
   GetRect=function() return 10,10,300,28 end,GetEffectiveScale=function() return 1 end,GetFrameLevel=function() return 1 end,SetAttribute=function(s,k,v) assert(not combat,"protected in combat") rawset(s,"attr",rawget(s,"attr") or {}) s.attr[k]=v end,
   RegisterEvent=function() end,SetNormalAtlas=function(s,a) s.atlas=a end,GetHighlightTexture=frame,SetHeight=function(s,h) s.h=h end,SetWidth=function(s,w) s.w=w end,GetStringWidth=function(s) return 6*#(s.text or ""):gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r","") end,SetRotation=function(s,r) s.rot=r end,
   CreateFontString=frame,CreateTexture=frame,CreateAnimationGroup=frame,CreateAnimation=frame,SetupMenu=function(s,fn) fn(s,{CreateRadio=function(_,t,sel,set,v) sel(v) radios=radios or {} radios[t]={sel=sel,set=set,v=v} end}) end,StartMoving=function() end}
  frames[#frames+1]=setmetatable(o,{__index=function(_,k) return m[k] or (k:match("^%u") and function() end or nil) end}) return o end
CreateFrame=function() return frame() end C_Texture={GetAtlasInfo=function() return {width=300,height=40} end} CreateColor=function(...) return {...} end
UIParent=frame() GameTooltip=frame() GameTooltip_Hide=function() end SlashCmdList={} ITEM_QUALITY_COLORS={[1]={hex="|cffffffff"}}
wipe=function(t) for k in pairs(t) do t[k]=nil end return t end
local log={} local rp=print print=function(...) log[#log+1]=table.concat({...}," ") end
now=1000 GetTime=function() return now end time=function() return now end
skills={{"Cooking",60,185}} GetProfessions=function() return nil,nil,nil,nil,1 end
GetProfessionInfo=function(i) return skills[i][1],nil,skills[i][2],skills[i][4],nil,nil,skills[i][3] end class="MAGE" UnitClass=function() return "x",class end
learned,bags,rep,npcguid,shop={}, {}, {}, nil, {}
C_SpellBook={IsSpellKnown=function(s) return learned[s] or false end}
C_TradeSkillUI={GetRecipeInfo=function() end}
C_Item={GetItemCount=function(i,b,_,r,a) assert(b and r and a) return bags[i] or 0 end,GetItemInfo=function(i) return "Item"..i,nil,1 end,GetItemIconByID=function() return 1 end,RequestLoadItemDataByID=function() end,GetItemNameByID=function() end}
C_Spell={GetSpellInfo=function() end} C_Reputation={GetFactionDataByID=function(f) return rep[f] end}
C_QuestLog={IsQuestFlaggedCompleted=function() return false end}
C_CurrencyInfo={GetCoinTextureString=function(c) return c.."c" end,GetCurrencyInfo=function() return {iconFileID=1} end}
local function V(x,y) return {GetXY=function() return x,y end} end CreateVector2D=V
-- each map is 1000x1000 yards, own patch of land; x = north, y = west
C_Map={GetWorldPosFromMapPos=function(m,p) local a,b=p:GetXY() return 0,V(m*10000-b*1000,-a*1000) end,GetBestMapForUnit=function() return pm end,
 GetPlayerMapPosition=function() return V(.5,.5) end,GetAreaInfo=function(a) return "Area"..a end,CanSetUserWaypointOnMap=function() return true end,SetUserWaypoint=function(p) wp=p return true end}
C_SuperTrack={SetSuperTrackedUserWaypoint=function() end}
UnitPosition=function() return px,py,0,cont or 0 end GetPlayerFacing=function() return 0 end UnitOnTaxi=function() return false end
GetRealZoneText=function() return zone or "" end InCombatLockdown=function() return combat end PlaySound=function(id) dings=(dings or 0)+1 lastSound=id return true,dings end StopSound=function(h) stopped=h end
faction="Alliance" UnitFactionGroup=function(u) if u=="npc" then return npcfaction end return faction end UnitName=function() return "New Guy" end UnitGUID=function() return npcguid end
GetMerchantNumItems=function() return #shop end GetMerchantItemID=function(i) return shop[i] end GetMerchantFilter=function() return 2 end soldout={}
C_MerchantFrame={GetItemInfo=function(i) return {numAvailable=soldout[shop[i]] and 0 or -1} end}
Settings={RegisterCanvasLayoutCategory=function() return {GetID=function() return 1 end} end,RegisterAddOnCategory=function() end,OpenToCategory=function() opened=true end}
today={year=2026,month=11,monthDay=20,hour=12} events={} C_DateAndTime={GetCurrentCalendarTime=function() return today end}
C_Calendar={OpenCalendar=function() end,GetMonthInfo=function() return {year=2026,month=10} end,GetNumDayEvents=function(o) return o==calOffset and #events or 0 end,GetDayEvent=function(_,_,i) return events[i] end}
C_Timer={NewTicker=function(s,fn) if s==1 then scan=fn end end,After=function(_,fn) later=fn end}
local ns={} for _,n in ipairs{"Data","Extra","RecipeScout"} do assert(loadfile("RecipeScout/"..n..".lua"))("RecipeScout",ns) end
local ev for _,f in ipairs(frames) do if f.scripts.OnEvent then ev=f.scripts.OnEvent end end
local win for _,f in ipairs(frames) do if f.scripts.OnUpdate then win=f end end
local function fire(e,...) ev(nil,e,...) end
RecipeScoutDB={soundID=31578} fire("ADDON_LOADED","RecipeScout") fire("PLAYER_LOGIN")
local function rows() local n={} if not win.shown then return n end for _,f in ipairs(frames) do if f.shown and f.price and f.entry then n[#n+1]=f.entry.item end end return n end
local function ok(c,m) rp((c and "ok   " or "FAIL ")..m) if not c then os.exit(1) end end
-- Kendor Kabonka (340), Stormwind 1453 at 74.4,36.4
pm=1453 px,py=1453*10000-364,-744 
px=px+100 scan() ok(win.shown and #rows()>0 and dings==1,"vendor 100 yd away shows, one ding, rows="..#rows())
win.scripts.OnUpdate(win,1) local ar for _,f in ipairs(frames) do if not ar and f.arrow and f.shown then ar=f end end
ok(math.abs(math.abs(ar.arrow.rot)-math.pi)<0.1,"arrow points south at vendor to the south ("..ar.dist.text..")")
scan() ok(dings==1,"no repeated ding") ok(lastSound==45142,"saved Epic loot default becomes Discovery")
RecipeScoutDB.soundID=31578 fire("ADDON_LOADED","RecipeScout") ok(RecipeScoutDB.soundID==31578,"Epic loot picked later is kept") RecipeScoutDB.soundID=45142
do local c=radios["Coins"] c.set(c.v) ok(lastSound==120 and dings==2 and c.sel(120) and RecipeScoutDB.soundID==120,"picking a sound saves and plays it")
local m=radios["Map ping"] m.set(m.v) ok(lastSound==3175 and stopped==2,"next pick stops the last preview") c.set(c.v)
px=px+9000 scan() now=now+700 px=px-9000 lastSound=nil scan() ok(lastSound==120,"alert uses the picked sound") end
do local gear for _,f in ipairs(frames) do if f.atlas=="questlog-icon-setting" then gear=f end end
combat=true gear.scripts.OnClick(gear) ok(not opened and log[#log]:find("combat"),"gear only says why in combat")
combat=false gear.scripts.OnClick(gear) ok(opened,"gear opens the settings") opened=nil end
local first=rows()[1] local before=#ns.vendors[340][6]
local function has(i) for _,x in ipairs(rows()) do if x==i then return true end end return false end
bags[first]=1 fire("BAG_UPDATE_DELAYED") scan() ok(not has(first),"recipe owned in bags/bank is hidden") bags[first]=nil
fire("BAG_UPDATE_DELAYED") scan() ok(has(first),"and returns when no longer owned")
fire("NEW_RECIPE_LEARNED",ns.recipes[first][1]) scan() ok(not has(first),"learned recipe is hidden")
px=px+400 scan() ok(not win.shown,"hidden out of range")
px=px-400 faction="Horde" fire("PLAYER_LOGIN") scan() ok(not has(2698),"Alliance vendor hidden from Horde") faction="Alliance" fire("PLAYER_LOGIN")
skills[1]={"Tailoring",300,197} fire("SKILL_LINES_CHANGED") scan() ok(not has(2698),"other professions' recipes hidden")
skills[1]={"Cooking",60,185} fire("SKILL_LINES_CHANGED")
-- sold out
scan() local n0=#rows() npcguid="Creature-0-1-2-3-340-0000" shop={2698} fire("MERCHANT_SHOW") scan() ok(#rows()<n0 and has(2698),"recipes missing from the open shop are hidden")
now=now+2000 fire("BAG_UPDATE_DELAYED") scan() ok(#rows()<n0 and has(2698),"not-sold recipes stay hidden")
local function mark(i) for _,f in ipairs(frames) do if win.shown and f.shown and f.price and f.entry and f.entry.item==i then return f.sub.text end end return "" end
ok(not mark(2698):find("limited"),"unlimited recipe has no mark")
soldout[2698]=true fire("MERCHANT_SHOW") ok(has(2698) and mark(2698):find("sold out"),"sold-out recipe stays, marked sold out")
now=now+2000 fire("BAG_UPDATE_DELAYED") scan() ok(mark(2698):find("limited"),"then marked limited after 30 min") soldout={}
shop={2698,false} fire("MERCHANT_SHOW") ok(later,"waits for items still loading") shop={2698,2697} later() scan() ok(has(2697),"then reads them")
-- a recipe missing on one visit comes back after a week
do shop={2698} fire("MERCHANT_SHOW") scan() ok(not has(2697),"missing recipe hidden") now=now+6*86400 fire("BAG_UPDATE_DELAYED") scan() ok(not has(2697),"still hidden after 6 days")
  now=now+2*86400 fire("BAG_UPDATE_DELAYED") scan() ok(has(2697),"listed again after 8 days")
  RecipeScoutDB.absent[340]={[2697]=0} RecipeScoutDB.visited[340]=now fire("ADDON_LOADED","RecipeScout") fire("BAG_UPDATE_DELAYED") scan() ok(not has(2697),"old for-good entry still hides")
  now=now+8*86400 fire("BAG_UPDATE_DELAYED") scan() ok(has(2697),"but now wears off too") RecipeScoutDB.absent[340]=nil end
-- holiday vendors: Khole Jinglepocket (Winter Veil, Stormwind), Gelvas Grimegate (Darkmoon Faire)
do local function at(y,m,d,h) today={year=y,month=m,monthDay=d,hour=h or 12} fire("CALENDAR_UPDATE_EVENT_LIST") scan() end
  local function near(npc) for _,f in ipairs(frames) do if win.shown and f.shown and f.dist and f.near and f.near.npc==npc then return true end end return false end
  local x,y=px,py px,py=1453*10000-592,-550 skills[1]={"Cooking",300,185} fire("SKILL_LINES_CHANGED")
  at(2026,12,15,5) ok(not near(13435),"Winter Veil vendor hidden before it opens") at(2026,12,15,6) ok(near(13435),"shown once it opens")
  at(2027,1,2,5) ok(near(13435),"and until it closes") at(2027,1,2,6) ok(not near(13435),"then hidden") at(2027,7,1) ok(not near(13435),"and in summer")
  ok(#ns.vendors[13435][6]>0,"data kept")
  skills[1]={"Leatherworking",300,ns.recipes[22729][2]} fire("SKILL_LINES_CHANGED") RecipeScoutDB.locked=true
  px,py=1429*10000-690,-414 at(2026,12,8) ok(not near(14828),"Faire in Mulgore: nothing in Elwynn") at(2027,1,5) ok(near(14828),"Faire in Elwynn: shown there")
  at(2027,1,11,4) ok(not near(14828),"hidden when it closes")
  local function time(m,d) return {year=2028,month=m,monthDay=d,hour=4} end
  calOffset=23 events={{eventID=264,calendarType="HOLIDAY",startTime=time(9,6),endTime=time(9,13)}} at(2028,9,7) ok(not near(14828),"calendar: Mulgore, so not in Elwynn")
  events[1].eventID=263 at(2028,9,7) ok(near(14828),"calendar: Elwynn, past the known dates") at(2028,9,13,4) ok(not near(14828),"calendar: over")
  events={} RecipeScoutDB.locked=false at(2026,11,20) px,py=x,y skills[1]={"Cooking",60,185} fire("SKILL_LINES_CHANGED") scan() end
-- hand-kept additions (Extra.lua)
do local x,y,p=px,py,pm local function at(map,mx,my) pm=map px,py=map*10000-my*10,-mx*10 end
  local function skill(n,rank,line,cap) skills[1]={n,rank,line,cap} fire("SKILL_LINES_CHANGED") scan() end
  at(1434,27.4,77.1) skill("Fishing",130,356,150) ok(has(16083),"fishing book listed at the old cap") skill("Fishing",130,356,225) ok(not has(16083),"gone once the cap is raised")
  at(1440,49.6,67.1) skill("Cooking",130,185,150) ok(has(16072),"cookbook listed") at(1417,27,58.8) skill("First Aid",130,129,150) ok(has(16084),"first aid book listed")
  at(1416,86,79.4) skill("Cooking",130,185,150) ok(not has(18160) and not has(7678),"Thistle Tea hidden from a mage")
  class="ROGUE" fire("PLAYER_LOGIN") scan() ok(has(18160) and not has(7678),"shown once to a rogue") class="MAGE" fire("PLAYER_LOGIN")
  at(1445,66.9,45.2) skill("Cooking",200,185,225) ok(has(21099) and has(21219),"Craig Nollward sells sagefish recipes")
  local function listed(i) for _,f in ipairs(frames) do if f.shown and f.text and type(f.text)=="table" and (f.text.text or ""):find("^%+%d+ more") then f.scripts.OnClick(f) break end end return has(i) end
  learned[10660]=true rep[576]={reaction=4,name="Timbermaw"} at(1448,65.69,2.81) skill("Leatherworking",300,165,300) ok(not listed(20253) and not has(15742),"Warbear Harness needs Friendly")
  rep[576].reaction=5 fire("UPDATE_FACTION") scan() ok(listed(20253) and not has(15742),"and shows once Friendly") learned[10660]=nil rep[576]=nil
  px,py,pm=x,y,p skill("Cooking",60,185) end
-- unknown vendor learned
npcguid="Creature-0-1-2-3-999999-0000" shop={2698} fire("MERCHANT_SHOW") ok(RecipeScoutDB.learned[999999]~=nil,"unknown vendor learned")
ok(RecipeScoutDB.learned[999999][2]=="","neutral vendor learned for both sides")
npcfaction="Horde" fire("MERCHANT_SHOW") ok(ns.vendors[999999][2]=="H","a later visit corrects its side") npcfaction=nil
npcguid="Player-1-2" fire("MERCHANT_SHOW")
-- dungeon vendor
cont=99 zone="Area1585" skills[1]={"Blacksmithing",300,164} RecipeScoutDB.locked=true fire("SKILL_LINES_CHANGED") scan() ok(win.shown and #rows()>0,"dungeon vendor shown inside the dungeon")
cont=0 zone="" skills[1]={"Tailoring",300,197} fire("SKILL_LINES_CHANGED")
for _,l in ipairs{185,171,164,333,202,129,165,197,186,356} do skills[1]={"x",300,l} fire("SKILL_LINES_CHANGED") SlashCmdList.RECIPESCOUT("test") SlashCmdList.RECIPESCOUT("test") SlashCmdList.RECIPESCOUT("zone") end
for _,c in ipairs{"","debug","toggle","toggle","huh"} do SlashCmdList.RECIPESCOUT(c) end ok(opened,"slash commands run")
local bad=0 for n,v in pairs(ns.vendors) do for _,i in ipairs(v[6]) do if not ns.recipes[i] or #ns.recipes[i]~=12 then bad=bad+1 end end if #v[5]%3~=0 then bad=bad+1 end end ok(bad==0,"data is consistent")

-- window limits: made-up vendors on an empty map, each with n recipes
do local pool={} for i,r in pairs(ns.recipes) do if r[2]==197 and r[3]<=300 and r[5]==0 and r[7]=="" and r[8]==0 and r[9]==0 and r[10]=="" and r[12]=="" then pool[#pool+1]=i end end table.sort(pool)
  RecipeScoutDB.locked=true skills[1]={"Tailoring",300,197} fire("SKILL_LINES_CHANGED") zone="" cont=0 pm=7777 px,py=7777*10000-500,-500
  local function lines(p) local t={} for _,f in ipairs(frames) do if f.shown and f.text and type(f.text)=="table" and f.text.text and f.text.text:find(p) then t[#t+1]=f end end return t end
  local function window(...) for i=1,9 do ns.vendors[880000+i]=nil end
    for k,n in ipairs{...} do local l={} for i=1,n do l[i]=pool[i] end ns.vendors[880000+k]={"Vendor"..k,"",false,0,{7777,50+k,50},l} end
    fire("BAG_UPDATE_DELAYED") scan() return #rows() end
  local function check(want,more,...) local n=window(...) local m={} for _,f in ipairs(lines("^%+%d+ more")) do m[#m+1]=f.text.text end m=table.concat(m," ")
    ok(n==want and m==more,table.concat({...},"+").." recipes: "..n.." shown "..m) end
  check(3,"",3) check(4,"",4) check(3,"+2 more",5) check(6,"+7 more +2 more",10,5)
  window(1,1,1,1,1) ok(#rows()==3 and #lines("and 2 more vendors: Vendor4, Vendor5")==1,"vendors past the third are named")
  window(10,5) local m=lines("^%+7 more")[1] m.scripts.OnClick(m) ok(#rows()==13 and #lines("^show less$")==1,"+7 more opens the whole list")
  scan() ok(#rows()==13,"and it stays open") m=lines("^show less")[1] m.scripts.OnClick(m) ok(#rows()==6,"show less closes it")
  window(40,1) m=lines("^%+37 more")[1] m.scripts.OnClick(m) local r=rows() ok(#r<40 and win.h<=768*.95 and win.wheel,"a very long list stays on the screen ("..#r.." rows, "..win.h.." px)")
  win.scripts.OnMouseWheel(win,-1) ok(rows()[1]==r[2],"and scrolls") for i=1,99 do win.scripts.OnMouseWheel(win,-1) end ok(#rows()==#r and #lines("of 40")==1,"to the end")
  do local info=C_Item.GetItemInfo C_Item.GetItemInfo=function(i) return "Pattern: "..("x"):rep(i%3==0 and 60 or i%3==1 and 25 or 8),nil,1 end scan()
    local over,named,short,cut=0,0,0,0 for _,f in ipairs(frames) do if f.shown and f.price and f.entry then local w=f.name.w+f.sub:GetStringWidth()+f.price:GetStringWidth()
    if w>304-42-6-8 then over=over+1 end if f.sub.text:find("Tailoring") then named=named+1 else short=short+1 end
      if f.name.w<f.name:GetStringWidth() then cut=cut+1 end end end
    ok(over==0 and named>0 and short>cut and cut>0,"name, skill and price fit on one line ("..named.." in full, "..short.." with only the number, "..cut.." of them cut off)")
    C_Item.GetItemInfo=info scan() end
  px=px+9000 scan() px=px-9000 scan() ok(#rows()==4 and not win.wheel,"walking away closes it")
  window(2,1) local r,v for _,f in ipairs(frames) do if f.shown and f.near and f.near.npc==880002 then if f.entry then r=f elseif f.dist then v=f end end end
  wp=nil r.scripts.OnClick(r) ok(wp and math.abs(wp.position:GetXY()-.52)<1e-9,"clicking a recipe sets its own vendor's waypoint")
  local b for _,f in ipairs(frames) do if f.attr then b=f end end
  ok(not b.shown,"mark button hidden until you point at a vendor") v.focus=true v.scripts.OnEnter(v)
  ok(b.shown and b.attr.macrotext=="/cleartarget\n/targetexact Vendor2\n/tm [@target,exists] 1\n/ping [@target,exists] 5","pointing at a vendor readies its marker and ping")
  wp=nil b.scripts.PostClick(b) ok(wp,"the same click sets the waypoint") fire("PLAYER_REGEN_DISABLED") ok(not b.shown,"mark button goes away in combat")
  combat=true v.scripts.OnEnter(v) scan() ok(not b.shown,"and isn't touched during it") wp=nil v.scripts.OnClick(v) ok(wp,"waypoint still works in combat") combat=false
  scan() ok(b.shown,"back after combat") RecipeScoutDB.mark=false scan() ok(b.shown and b.attr.macrotext:find("/ping") and not b.attr.macrotext:find("/tm"),"ping without the marker")
  RecipeScoutDB.mark=true RecipeScoutDB.ping=false scan() ok(b.attr.macrotext:find("/tm") and not b.attr.macrotext:find("/ping"),"marker without the ping")
  RecipeScoutDB.mark=false scan() ok(not b.shown,"off when both are unticked") RecipeScoutDB.mark=true RecipeScoutDB.ping=true v.focus=nil
  window() end

-- the reported case: Qia in Everlook. arg[1] = SavedVariables folder with the real What's It For? records (optional)
do pm=1452 px,py=1452*10000-372,-612 cont=0 RecipeScoutDB.locked=false npcguid="Creature-0-1-2-3-11189-0000" shop={14526,14481} soldout={}
for _,l in ipairs{197,333} do skills[1]={"x",300,l} fire("SKILL_LINES_CHANGED") scan()
  local want=l==197 and 14468 or 16221 ok(has(want),"Qia lists "..want.." before any visit")
  fire("MERCHANT_SHOW") ok(not has(want),"gone once her shop lacks it") RecipeScoutDB.absent,RecipeScoutDB.visited={},{} end
if arg[1] then dofile(arg[1].."/WhatsItFor.lua") fire("PLAYER_LOGIN")
  skills[1]={"x",300,197} fire("SKILL_LINES_CHANGED") scan()
  ok(not has(14468) and has(14481) and has(14526),"real records: Qia lists only what she sells") ok(not mark(14481):find("limited"),"and not as limited")
  RecipeScoutDB.limited[11189]={[14481]=true} fire("BAG_UPDATE_DELAYED") scan() ok(mark(14481):find("limited"),"limited mark still works") end
end
