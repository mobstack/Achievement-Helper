--[[
  ACHIEVEMENT HELPER
  For Repentance and Repentance+. No other mods needed.

  * Press U to open the helper. It has five tabs:
      This run    - what this run can still unlock, and how close you are
      All         - every achievement you are missing, and how to get it
      Boss guide  - how to reach each boss, and what it gives this character
      Easy next   - the easiest ones to go for
      Help        - explains all of this inside the game
  * Space pins an achievement, so it stays on screen while you play.
  * E marks a "?" one as already done, so it goes away. Q twice does that for the whole group.
  * Browsing needs a room without enemies. In a fight, U only shows the first tab.
  * A short reminder shows at the start of each floor.
  * You get a message when you are one step away from an unlock.

  How it knows what you already have:
  * Items, trinkets, cards and pills: the game tells mods if these are unlocked.
  * Everything else (characters, co-op babies...) is marked "?" because the game does not
    tell mods. With the REPENTOGON script extender installed, everything is known.
  * Whatever you earn while this mod is on is remembered.
]]

local mod = RegisterMod("Achievement Helper", 1)
local json = require("json")
local DATA = require("scripts.unlock_predictor_data")

local game = Game()

local TOGGLE_KEY = Keyboard.KEY_U

local settings = {
  FloorReminder = true, -- short list at the start of each floor
  Alerts = true,        -- "one more to go" messages
  MapButton = false,    -- also show the full list while holding the map button (for controllers)
  ShowUnsure = true,    -- show unlocks marked with "?"
  Pinned = 0,           -- achievement that stays on screen, 0 = none
}

--------------------------------------------------------------------------------
-- Saved data
--------------------------------------------------------------------------------

local earned = {} -- ["achievement id"] = true, for everything seen while the mod was on
local manual = {} -- ["achievement id"] = true, for "?" ones the player marked as done
local marks = {}  -- ["character/goal"] = 1 normal, 2 hard

local function newRun()
  return {
    shops = 0, spent = 0, bestSpent = 0, hadFullPurse = false,
    cleanFloors = 0, hurtThisFloor = false, alerted = {},
  }
end
local run = newRun()
local runActive = false

local function save()
  mod:SaveData(json.encode({ settings = settings, earned = earned, manual = manual, marks = marks, run = run }))
end

local function load(isContinued)
  run = newRun()
  if not mod:HasData() then return end
  local ok, data = pcall(json.decode, mod:LoadData())
  if not ok or type(data) ~= "table" then return end
  if type(data.earned) == "table" then earned = data.earned end
  if type(data.manual) == "table" then manual = data.manual end
  if type(data.marks) == "table" then marks = data.marks end
  local function restore(target, source)
    if type(source) ~= "table" then return end
    for key, value in pairs(target) do
      if type(source[key]) == type(value) then target[key] = source[key] end
    end
  end
  restore(settings, data.settings)
  if isContinued then restore(run, data.run) end
end

--------------------------------------------------------------------------------
-- What is already unlocked
--------------------------------------------------------------------------------

local DONE, LOCKED, UNSURE = "done", "locked", "unsure"

local sources -- [achievement id] = list of item, trinket, card and pill configs it unlocks
local function buildSources()
  sources = {}
  local config = Isaac.GetItemConfig()
  local function scan(size, get)
    for id = 1, size - 1 do
      local entry = get(id)
      if entry and entry.AchievementID and entry.AchievementID > 0 then
        sources[entry.AchievementID] = sources[entry.AchievementID] or {}
        table.insert(sources[entry.AchievementID], entry)
      end
    end
  end
  scan(config:GetCollectibles().Size, function(id) return config:GetCollectible(id) end)
  scan(config:GetTrinkets().Size, function(id) return config:GetTrinket(id) end)
  scan(config:GetCards().Size, function(id) return config:GetCard(id) end)
  scan(config:GetPillEffects().Size, function(id) return config:GetPillEffect(id) end)
end

-- Some items never show up for a character or mode, and then look locked even when they are not
local function isBlockedThisRun(entry)
  local ok, tags = pcall(function() return entry.Tags end)
  if not ok or type(tags) ~= "number" then return false end
  local character = Isaac.GetPlayer(0):GetPlayerType()
  local function has(tag) return tags & tag ~= 0 end
  if has(ItemConfig.TAG_NO_KEEPER)
    and (character == PlayerType.PLAYER_KEEPER or character == PlayerType.PLAYER_KEEPER_B) then return true end
  if has(ItemConfig.TAG_NO_LOST_BR) and character == PlayerType.PLAYER_THELOST then return true end
  if has(ItemConfig.TAG_NO_GREED) and game:IsGreedMode() then return true end
  if has(ItemConfig.TAG_NO_CHALLENGE) and game.Challenge ~= Challenge.CHALLENGE_NULL then return true end
  return false
end

-- What the game itself says
local function askGame(id)
  if earned[tostring(id)] then return DONE end
  if REPENTOGON then
    local ok, unlocked = pcall(function() return Isaac.GetPersistentGameData():Unlocked(id) end)
    if ok then return unlocked and DONE or LOCKED end
  end
  if not sources then buildSources() end
  local list = sources[id]
  if not list then return UNSURE end
  local blocked = false
  for _, entry in ipairs(list) do
    if entry:IsAvailable() then return DONE end
    blocked = blocked or isBlockedThisRun(entry)
  end
  return blocked and UNSURE or LOCKED
end

local function getRawStatus(id)
  local status = askGame(id)
  if status == UNSURE and manual[tostring(id)] then return DONE end
  return status
end

local derived = {} -- worked out from other achievements, see "Working things out" below

local function getStatus(id)
  local status = getRawStatus(id)
  if status == UNSURE then return derived[id] or UNSURE end
  return status
end

--------------------------------------------------------------------------------
-- Who you are playing
--------------------------------------------------------------------------------

local CHARACTER_KEYS = {
  [PlayerType.PLAYER_ISAAC] = "ISAAC", [PlayerType.PLAYER_MAGDALENE] = "MAGDALENE",
  [PlayerType.PLAYER_CAIN] = "CAIN", [PlayerType.PLAYER_JUDAS] = "JUDAS",
  [PlayerType.PLAYER_BLACKJUDAS] = "JUDAS", [PlayerType.PLAYER_BLUEBABY] = "BLUEBABY",
  [PlayerType.PLAYER_EVE] = "EVE", [PlayerType.PLAYER_SAMSON] = "SAMSON",
  [PlayerType.PLAYER_AZAZEL] = "AZAZEL", [PlayerType.PLAYER_LAZARUS] = "LAZARUS",
  [PlayerType.PLAYER_LAZARUS2] = "LAZARUS", [PlayerType.PLAYER_EDEN] = "EDEN",
  [PlayerType.PLAYER_THELOST] = "THELOST", [PlayerType.PLAYER_LILITH] = "LILITH",
  [PlayerType.PLAYER_KEEPER] = "KEEPER", [PlayerType.PLAYER_APOLLYON] = "APOLLYON",
  [PlayerType.PLAYER_THEFORGOTTEN] = "THEFORGOTTEN", [PlayerType.PLAYER_THESOUL] = "THEFORGOTTEN",
  [PlayerType.PLAYER_BETHANY] = "BETHANY", [PlayerType.PLAYER_JACOB] = "JACOB",
  [PlayerType.PLAYER_ESAU] = "JACOB",
}
local TAINTED_KEYS = {
  [PlayerType.PLAYER_ISAAC_B] = "ISAAC", [PlayerType.PLAYER_MAGDALENE_B] = "MAGDALENE",
  [PlayerType.PLAYER_CAIN_B] = "CAIN", [PlayerType.PLAYER_JUDAS_B] = "JUDAS",
  [PlayerType.PLAYER_BLUEBABY_B] = "BLUEBABY", [PlayerType.PLAYER_EVE_B] = "EVE",
  [PlayerType.PLAYER_SAMSON_B] = "SAMSON", [PlayerType.PLAYER_AZAZEL_B] = "AZAZEL",
  [PlayerType.PLAYER_LAZARUS_B] = "LAZARUS", [PlayerType.PLAYER_LAZARUS2_B] = "LAZARUS",
  [PlayerType.PLAYER_EDEN_B] = "EDEN", [PlayerType.PLAYER_THELOST_B] = "THELOST",
  [PlayerType.PLAYER_LILITH_B] = "LILITH", [PlayerType.PLAYER_KEEPER_B] = "KEEPER",
  [PlayerType.PLAYER_APOLLYON_B] = "APOLLYON", [PlayerType.PLAYER_THEFORGOTTEN_B] = "THEFORGOTTEN",
  [PlayerType.PLAYER_THESOUL_B] = "THEFORGOTTEN", [PlayerType.PLAYER_BETHANY_B] = "BETHANY",
  [PlayerType.PLAYER_JACOB_B] = "JACOB", [PlayerType.PLAYER_JACOB2_B] = "JACOB",
}

-- Returns key, isTainted. Modded characters return nil.
local function getCharacter()
  local character = Isaac.GetPlayer(0):GetPlayerType()
  if CHARACTER_KEYS[character] then return CHARACTER_KEYS[character], false end
  if TAINTED_KEYS[character] then return TAINTED_KEYS[character], true end
  return nil, false
end

--------------------------------------------------------------------------------
-- Goals: which ones can this run still reach?
--------------------------------------------------------------------------------

local GOAL_NAMES = {
  heart = "Mom's Heart", rush = "Boss Rush", isaac = "Isaac", satan = "Satan", bluebaby = "???",
  lamb = "The Lamb", megasatan = "Mega Satan", hush = "Hush", delirium = "Delirium",
  mother = "Mother", beast = "The Beast", closet = "Home closet (Red Key)",
  greed = "Ultra Greed", greedier = "Ultra Greedier",
}
local GOAL_ORDER = {
  "rush", "heart", "hush", "isaac", "satan", "bluebaby", "lamb", "megasatan", "delirium",
  "mother", "beast", "closet", "greed", "greedier",
}
-- Unlocks anyone can get from a goal the first time
local FIRST_TIME = {
  satan = { 3 }, lamb = { 348 }, megasatan = { 340 }, hush = { 320 }, delirium = { 357 },
  mother = { 405, 635 },
}
-- Tainted characters need several bosses for some unlocks
local TAINTED_GROUPS = {
  four = { "isaac", "bluebaby", "satan", "lamb" },
  two = { "rush", "hush" },
}
local REPENTOGON_MARKS = {
  isaac = "Isaac", bluebaby = "BlueBaby", satan = "Satan", lamb = "Lamb", rush = "BossRush", hush = "Hush",
}

local function isHard()
  return game.Difficulty == Difficulty.DIFFICULTY_HARD
end

local function timeLeft(parTime)
  local frames = parTime - game.TimeCounter
  if frames <= 0 then return nil end
  return string.format("%d:%02d left", frames // 1800, (frames % 1800) // 30)
end

-- Returns canReach, short status text, isNext
local function checkGoal(goal)
  if game:IsGreedMode() then
    if goal == "greedier" then return game.Difficulty == Difficulty.DIFFICULTY_GREEDIER, "", true end
    return goal == "greed", "", true
  end
  if goal == "greed" or goal == "greedier" then return false end

  local level = game:GetLevel()
  local stage, stageType = level:GetStage(), level:GetStageType()
  local altPath = stageType == StageType.STAGETYPE_REPENTANCE or stageType == StageType.STAGETYPE_REPENTANCE_B
  local isCorpse = altPath and (stage == LevelStage.STAGE4_1 or stage == LevelStage.STAGE4_2)
  local isHome = stage == LevelStage.STAGE8
  local here = "this floor"

  if isHome or level:IsAscent() then
    return goal == "beast" or goal == "closet", isHome and here or "", true
  end
  if goal == "beast" or goal == "closet" then return stage <= LevelStage.STAGE3_2, "" end
  if goal == "mother" then
    if isCorpse then return true, stage == LevelStage.STAGE4_2 and here or "next floor", true end
    return stage <= LevelStage.STAGE3_2, ""
  end
  if isCorpse then return false end

  if goal == "rush" then
    if stage > LevelStage.STAGE3_2 or game:GetStateFlag(GameStateFlag.STATE_BOSSRUSH_DONE) then return false end
    local left = timeLeft(game.BossRushParTime)
    return left ~= nil, left, true
  elseif goal == "heart" then
    -- The unlock only counts on Hard
    return isHard() and stage <= LevelStage.STAGE4_2, stage == LevelStage.STAGE4_2 and here or "", stage >= 7
  elseif goal == "hush" then
    if stage == LevelStage.STAGE4_3 then return true, here, true end
    if stage > LevelStage.STAGE4_2 then return false end
    local left = timeLeft(game.BlueWombParTime)
    return left ~= nil, left, stage >= 7
  elseif goal == "isaac" or goal == "satan" then
    local wanted = goal == "isaac" and StageType.STAGETYPE_WOTL or StageType.STAGETYPE_ORIGINAL
    if stage == LevelStage.STAGE5 then return stageType == wanted, here, true end
    return stage < LevelStage.STAGE5, ""
  elseif goal == "bluebaby" or goal == "lamb" then
    -- Cathedral leads to the Chest, Sheol leads to the Dark Room
    local wanted = goal == "bluebaby" and StageType.STAGETYPE_WOTL or StageType.STAGETYPE_ORIGINAL
    if stage >= LevelStage.STAGE5 and stage <= LevelStage.STAGE6 then
      return stageType == wanted, stage == LevelStage.STAGE6 and here or "next floor", true
    end
    return stage < LevelStage.STAGE5, ""
  elseif goal == "megasatan" then
    return stage <= LevelStage.STAGE6, stage == LevelStage.STAGE6 and here or "", stage == LevelStage.STAGE6
  elseif goal == "delirium" then
    return stage <= LevelStage.STAGE7, stage == LevelStage.STAGE7 and here or "", stage == LevelStage.STAGE7
  end
  return false
end

local function hasMark(character, goal)
  if marks[character .. "_B/" .. goal] then return true end
  if REPENTOGON and Isaac.GetCompletionMarks then
    local ok, value = pcall(function()
      return Isaac.GetCompletionMarks(Isaac.GetPlayer(0):GetPlayerType())[REPENTOGON_MARKS[goal]]
    end)
    return ok and type(value) == "number" and value > 0
  end
  return false
end

-- Achievements a goal gives, as { {id, note}, ... }
local function getGoalUnlocks(goal)
  local list = {}
  local character, tainted = getCharacter()
  if character then
    local own = (tainted and DATA.tainted or DATA.characters)[character]
    if own[goal] then list[#list + 1] = { own[goal] } end
    if tainted then
      for group, goals in pairs(TAINTED_GROUPS) do
        local isPart, count = false, 0
        for _, g in ipairs(goals) do
          if g == goal then isPart = true end
          if hasMark(character, g) then count = count + 1 end
        end
        if isPart and not hasMark(character, goal) then
          -- Without REPENTOGON, bosses beaten before this mod was installed are unknown
          local note = "needs " .. #goals .. " bosses"
          if REPENTOGON or count > 0 then note = count .. "/" .. #goals .. " bosses" end
          list[#list + 1] = { own[group], note }
        end
      end
    end
  end
  for _, id in ipairs(FIRST_TIME[goal] or {}) do list[#list + 1] = { id, nil, true } end
  return list
end

-- Unlocks are off in custom seeds, and challenges only give their own unlock
local function getRunProblem()
  if game:GetSeeds():IsCustomRun() and game.Challenge == Challenge.CHALLENGE_NULL then
    return "Seeded run: achievements are turned off"
  end
  return nil
end

local function getGoals()
  local list = {}
  if getRunProblem() then return list end
  if game.Challenge ~= Challenge.CHALLENGE_NULL then
    local id = DATA.challenges[game.Challenge]
    if id and getStatus(id) ~= DONE then
      list[1] = { name = "Finish this challenge", unlock = DATA.names[id], status = getStatus(id), info = "", next = true }
    end
    return list
  end
  for order, goal in ipairs(GOAL_ORDER) do
    local canReach, info, isNext = checkGoal(goal)
    if canReach then
      for _, unlock in ipairs(getGoalUnlocks(goal)) do
        local id, note, firstTime = unlock[1], unlock[2], unlock[3]
        local status = getStatus(id)
        -- First-time unlocks are only worth a line when we know they are missing
        local show = status == LOCKED or (status == UNSURE and settings.ShowUnsure and not firstTime)
        if show then
          list[#list + 1] = {
            name = GOAL_NAMES[goal], unlock = DATA.names[id], status = status,
            info = note or info or "", next = isNext, order = order,
          }
        end
      end
    end
  end
  table.sort(list, function(a, b)
    if (a.next or false) ~= (b.next or false) then return a.next or false end
    if a.order ~= b.order then return a.order < b.order end
    return a.unlock < b.unlock
  end)
  return list
end

--------------------------------------------------------------------------------
-- Working things out: many "?" ones follow from others the game does tell us about
--------------------------------------------------------------------------------

-- Each step needs more of the same thing than the one before it. Ids in one step need the same amount.
local CHAINS = {
  -- Mom, then Mom's Heart kills
  { { 4, 5, 6, 166, 265, 266, 269, 272, 274, 278 }, { 150 }, { 8, 159 }, { 139 }, { 33 }, { 140 }, { 141 },
    { 10 }, { 11, 162 }, { 32, 234 }, { 34, 279, 342 }, { 343 }, { 344 }, { 345 } },
  -- Shop donations
  { { 134 }, { 151 }, { 135 }, { 152 }, { 136 }, { 153 }, { 137 }, { 154 }, { 59 }, { 138 } },
  -- Greed Machine donations
  { { 242 }, { 243 }, { 244 }, { 245 }, { 246 }, { 247 }, { 248 }, { 341 }, { 249 }, { 250 }, { 275 }, { 251 } },
  { { 57, 271, 281 }, { 68 } },   -- Isaac kills
  { { 3 }, { 78 } },              -- Satan kills
  { { 85 }, { 350 } },            -- rocks
  { { 28 }, { 12 } },             -- tinted rocks
  { { 66 }, { 380 } },            -- angel items
  { { 142 }, { 376 }, { 383 } },  -- devil deals
  { { 346 }, { 347 } },           -- ??? with several characters
  { { 359 }, { 385 } },           -- beds
  { { 354 }, { 325 } },           -- daily runs
  { { 322 }, { 323 } },           -- win streaks
  { { 321 }, { 360 }, { 337 } },  -- victory laps
  { { 320 }, { 407 } },           -- Hush kills
  { { 338, 357 } }, { { 405, 510, 511, 635 } }, { { 58, 370 } }, { { 178, 352 } }, { { 65, 161 } },
  { { 1, 158, 163 } }, { { 37, 351 } }, { { 38, 365 } }, { { 39, 368 } }, { { 40, 374 } },
}

-- You need the character before you can get anything with them
local CHARACTER_UNLOCKS = {
  MAGDALENE = 1, CAIN = 2, JUDAS = 3, BLUEBABY = 32, EVE = 42, SAMSON = 67, AZAZEL = 79, LAZARUS = 80,
  EDEN = 81, THELOST = 82, LILITH = 199, KEEPER = 251, APOLLYON = 340, THEFORGOTTEN = 390,
  BETHANY = 404, JACOB = 405,
}
-- Beating a boss with anyone also gives these
local BOSS_GIVES = {
  satan = { 3, 4 }, isaac = { 4 }, bluebaby = { 4, 155 }, lamb = { 4, 155, 348 }, megasatan = { 4, 155, 340 },
  hush = { 4, 320 }, delirium = { 4, 338, 357 }, mother = { 4, 405, 635 }, beast = { 4, 405, 635 }, heart = { 4 },
  rush = { 4 },
}

local function deduce()
  derived = {}
  local function setDone(id)
    if id then derived[id] = DONE end
  end
  local current, currentTainted = getCharacter()
  if current then
    setDone(CHARACTER_UNLOCKS[current])
    if currentTainted then setDone(DATA.characters[current].closet) end
  end
  for character, goals in pairs(DATA.characters) do
    for goal, id in pairs(goals) do
      if getRawStatus(id) == DONE then
        setDone(CHARACTER_UNLOCKS[character])
        for _, other in ipairs(BOSS_GIVES[goal] or {}) do setDone(other) end
      end
    end
    for goal, id in pairs(DATA.tainted[character]) do
      if getRawStatus(id) == DONE then
        setDone(CHARACTER_UNLOCKS[character])
        setDone(goals.closet)
        for _, other in ipairs(BOSS_GIVES[goal] or {}) do setDone(other) end
      end
    end
  end
  for _, chain in ipairs(CHAINS) do
    local lastDone, firstLocked = 0, #chain + 1
    for step, ids in ipairs(chain) do
      for _, id in ipairs(ids) do
        local status = getStatus(id)
        if status == DONE then lastDone = step end
        if status == LOCKED then firstLocked = math.min(firstLocked, step) end
      end
    end
    for step, ids in ipairs(chain) do
      for _, id in ipairs(ids) do
        if step <= lastDone then
          derived[id] = DONE
        elseif step >= firstLocked then
          derived[id] = LOCKED
        end
      end
    end
  end
end

--------------------------------------------------------------------------------
-- Feats: things you can do inside a run
--------------------------------------------------------------------------------

local function countItems(player, test)
  local config = Isaac.GetItemConfig()
  local total = 0
  for id = 1, config:GetCollectibles().Size - 1 do
    if player:HasCollectible(id, true) then
      local entry = config:GetCollectible(id)
      if entry and test(entry) then total = total + player:GetCollectibleNum(id, true) end
    end
  end
  return total
end

local function tagged(tag)
  return function(player)
    return countItems(player, function(entry) return entry:HasTags(tag) end)
  end
end

local function owned(...)
  local ids = { ... }
  return function(player)
    local total = 0
    for _, id in ipairs(ids) do
      if player:HasCollectible(id, true) then total = total + 1 end
    end
    return total
  end
end

-- { achievement ids, text, amount needed, function that counts }
local FEATS = {
  { { 1 }, "Red heart containers", 7, function(p) return p:GetMaxHearts() // 2 end },
  { { 2 }, "Hold coins", 55, function(p) return p:GetNumCoins() end },
  { { 80 }, "Soul or black hearts", 4, function(p) return p:GetSoulHearts() // 2 end },
  { { 79 }, "Devil deals this run", 3, function() return game:GetDevilRoomDeals() end },
  { { 67 }, "Floors without damage", 2, function() return run.cleanFloors end },
  { { 65 }, "Guppy items", 3, tagged(ItemConfig.TAG_GUPPY) },
  { { 178, 352 }, "Fly items (Beelzebub)", 3, tagged(ItemConfig.TAG_FLY) },
  { { 35 }, "Mom items", 3, tagged(ItemConfig.TAG_MOM) },
  { { 31 }, "Dead things items", 2, tagged(ItemConfig.TAG_DEAD) },
  { { 406 }, "Star items", 3, tagged(ItemConfig.TAG_STARS) },
  { { 367 }, "Battery items", 2, tagged(ItemConfig.TAG_BATTERY) },
  { { 369 }, "Technology items", 2, tagged(ItemConfig.TAG_TECH) },
  { { 378 }, "Tears up items", 10, tagged(ItemConfig.TAG_TEARS_UP) },
  { { 355 }, "Familiars", 5, function(p)
    return countItems(p, function(entry) return entry.Type == ItemType.ITEM_FAMILIAR end)
  end },
  { { 330 }, "Items this run", 50, function(p) return p:GetCollectibleCount() end },
  { { 144 }, "Cubes of Meat", 4, function(p)
    return p:GetCollectibleNum(CollectibleType.COLLECTIBLE_CUBE_OF_MEAT, true)
  end },
  { { 19 }, "Balls of Bandages", 4, function(p)
    return p:GetCollectibleNum(CollectibleType.COLLECTIBLE_BALL_OF_BANDAGES, true)
  end },
  { { 58, 370 }, "Angel key pieces", 2,
    owned(CollectibleType.COLLECTIBLE_KEY_PIECE_1, CollectibleType.COLLECTIBLE_KEY_PIECE_2) },
  { { 381 }, "Battery, 9 Volt, Car Battery", 3,
    owned(CollectibleType.COLLECTIBLE_BATTERY, CollectibleType.COLLECTIBLE_9_VOLT, CollectibleType.COLLECTIBLE_CAR_BATTERY) },
  { { 379 }, "Shops visited this run", 6, function() return run.shops end },
  { { 582 }, "Coins spent in one shop", 40, function() return run.bestSpent end },
  { { 388 }, "Blue flies at once", 20, function()
    return #Isaac.FindByType(EntityType.ENTITY_FAMILIAR, FamiliarVariant.BLUE_FLY)
  end },
  { { 583 }, "99 coins, then spend all", 99, function(p)
    if run.hadFullPurse then return p:GetNumCoins() == 0 and 99 or 98 end
    return math.min(98, p:GetNumCoins())
  end },
}

local function getFeats()
  local list = {}
  if getRunProblem() or game.Challenge ~= Challenge.CHALLENGE_NULL then return list end
  local player = Isaac.GetPlayer(0)
  for index, feat in ipairs(FEATS) do
    local have = feat[4](player)
    for _, id in ipairs(feat[1]) do
      local status = getStatus(id)
      if status ~= DONE then
        if have >= feat[3] then
          earned[tostring(id)] = true
        elseif have > 0 and (status == LOCKED or settings.ShowUnsure) then
          list[#list + 1] = {
            id = id, name = feat[2], unlock = DATA.names[id], status = status,
            have = have, need = feat[3], closeness = have / feat[3], order = index,
          }
        end
      end
    end
  end
  return list
end

--------------------------------------------------------------------------------
-- Lifetime counters. The game only shares these through REPENTOGON.
--------------------------------------------------------------------------------

local COUNTERS = {
  { "MOM_KILLS", "Mom's Heart kills", { { 2, 150 }, { 3, 8 }, { 4, 139 }, { 5, 33 }, { 6, 140 }, { 7, 141 },
    { 8, 10 }, { 9, 11 }, { 10, 234 }, { 11, 34 }, { 16, 343 }, { 21, 344 }, { 30, 345 } } },
  { "ISAAC_KILLS", "Isaac boss kills", { { 5, 57 }, { 10, 68 } } },
  { "SATAN_KILLS", "Satan kills", { { 5, 78 } } },
  { "ROCKS_DESTROYED", "Rocks destroyed", { { 100, 85 }, { 500, 350 } } },
  { "TINTED_ROCKS_DESTROYED", "Tinted rocks destroyed", { { 10, 28 }, { 100, 12 } } },
  { "POOP_DESTROYED", "Poops destroyed", { { 100, 145 } } },
  { "SHOPKEEPER_KILLED", "Shopkeepers blown up", { { 20, 61 } } },
  { "DEATHS", "Deaths", { { 100, 30 } } },
  { "ARCADES_ENTERED", "Arcades visited", { { 10, 26 } } },
  { "SHELLGAMES_PLAYED", "Shell games played", { { 100, 64 } } },
  { "ANGEL_DEALS_TAKEN", "Angel items taken", { { 10, 66 }, { 25, 380 } } },
  { "DEVIL_DEALS_TAKEN", "Devil deals taken", { { 20, 142 }, { 25, 376 }, { 50, 383 } } },
  { "BLOOD_DONATION_MACHINE_USED", "Blood donations", { { 30, 147 } } },
  { "SLOT_MACHINES_BROKEN", "Slot machines blown up", { { 30, 148 } } },
  { "DONATION_MACHINE_COUNTER", "Shop donations", { { 10, 134 }, { 20, 151 }, { 50, 135 }, { 100, 152 },
    { 150, 136 }, { 200, 153 }, { 400, 137 }, { 600, 154 }, { 900, 59 }, { 999, 138 } } },
  { "CARDS_USED", "Cards used", { { 20, 362 } } },
  { "SHOP_ITEMS_BOUGHT", "Things bought", { { 50, 364 } } },
  { "CHESTS_OPENED_WITH_KEY", "Locked chests opened", { { 20, 371 } } },
  { "BEDS_USED", "Beds slept in", { { 10, 385 } } },
}

local function getCounters()
  local list = {}
  if not REPENTOGON or not EventCounter then return list end
  pcall(function()
    local saved = Isaac.GetPersistentGameData()
    for index, counter in ipairs(COUNTERS) do
      local have = saved:GetEventCounter(EventCounter[counter[1]])
      for _, step in ipairs(counter[3]) do
        if have < step[1] and getStatus(step[2]) == LOCKED then
          list[#list + 1] = {
            id = step[2], name = counter[2], unlock = DATA.names[step[2]], status = LOCKED,
            have = have, need = step[1], closeness = have / step[1], order = 100 + index,
          }
          break
        end
      end
    end
  end)
  return list
end

local function getProgress()
  local list = getFeats()
  for _, entry in ipairs(getCounters()) do list[#list + 1] = entry end
  table.sort(list, function(a, b)
    if a.closeness ~= b.closeness then return a.closeness > b.closeness end
    if a.order ~= b.order then return a.order < b.order end
    return a.id < b.id
  end)
  return list
end

--------------------------------------------------------------------------------
-- Watching the run
--------------------------------------------------------------------------------

local toast = { text = "", untilFrame = -1 }
local reminderUntil = -1
local ui = { open = false, tab = 1, group = 1, row = 1, frozen = {} }
local releaseControls, updatePin -- defined further down
local cachedGoals, cachedProgress, cachedAt = {}, {}, -100

local function refresh()
  local now = game:GetFrameCount()
  if now - cachedAt < 15 and now >= cachedAt then return end
  cachedAt = now
  cachedGoals, cachedProgress = getGoals(), getProgress()
end

local function goalBeaten(goal)
  if getRunProblem() or game.Challenge ~= Challenge.CHALLENGE_NULL then return end
  local character, tainted = getCharacter()
  if not character then return end
  if goal == "heart" and not isHard() then return end
  local names = {}
  local function earn(id)
    if id and getStatus(id) ~= DONE then names[#names + 1] = DATA.names[id] end
    if id then earned[tostring(id)] = true end
  end
  if tainted then
    marks[character .. "_B/" .. goal] = isHard() and 2 or 1
    earn(DATA.tainted[character][goal])
    for group, goals in pairs(TAINTED_GROUPS) do
      local all, isPart = true, false
      for _, g in ipairs(goals) do
        if g == goal then isPart = true end
        if not hasMark(character, g) then all = false end
      end
      if all and isPart then earn(DATA.tainted[character][group]) end
    end
  else
    marks[character .. "/" .. goal] = isHard() and 2 or 1
    earn(DATA.characters[character][goal])
  end
  for _, id in ipairs(FIRST_TIME[goal] or {}) do earned[tostring(id)] = true end
  cachedAt = -100
  deduce()
  save()
end

local BOSS_ROOM_GOALS = {
  [8] = "heart", [25] = "heart", [24] = "satan", [39] = "isaac", [40] = "bluebaby",
  [54] = "lamb", [63] = "hush", [70] = "delirium", [88] = "mother",
}

function mod:onRoomCleared()
  if not runActive then return nil end
  local room = game:GetRoom()
  if room:GetType() == RoomType.ROOM_BOSSRUSH then
    goalBeaten("rush")
  elseif game:IsGreedMode() then
    if game:GetLevel():GetStage() == LevelStage.STAGE7_GREED and room:GetType() == RoomType.ROOM_BOSS then
      goalBeaten("greed")
      if game.Difficulty == Difficulty.DIFFICULTY_GREEDIER then goalBeaten("greedier") end
    end
  elseif room:GetType() == RoomType.ROOM_BOSS then
    local goal = BOSS_ROOM_GOALS[room:GetBossID()]
    if goal then goalBeaten(goal) end
  end
  return nil
end
mod:AddCallback(ModCallbacks.MC_PRE_SPAWN_CLEAN_AWARD, mod.onRoomCleared)

-- These two end the run without an ordinary room clear
function mod:onMegaSatanKilled()
  if runActive and game:GetLevel():GetStage() == LevelStage.STAGE6 then goalBeaten("megasatan") end
end
mod:AddCallback(ModCallbacks.MC_POST_ENTITY_KILL, mod.onMegaSatanKilled, EntityType.ENTITY_MEGA_SATAN_2)

function mod:onBeastKilled(entity)
  if runActive and entity.Variant == 0 then goalBeaten("beast") end
end
mod:AddCallback(ModCallbacks.MC_POST_ENTITY_KILL, mod.onBeastKilled, EntityType.ENTITY_BEAST)

function mod:onPlayerHurt(_, amount, flags)
  if runActive and amount > 0 and flags & DamageFlag.DAMAGE_FAKE == 0 then
    run.hurtThisFloor = true
    run.cleanFloors = 0
  end
  return nil
end
mod:AddCallback(ModCallbacks.MC_ENTITY_TAKE_DMG, mod.onPlayerHurt, EntityType.ENTITY_PLAYER)

local lastCoins = 0

local function watchCoins()
  local coins = Isaac.GetPlayer(0):GetNumCoins()
  if coins >= 99 then run.hadFullPurse = true end
  if game:GetRoom():GetType() == RoomType.ROOM_SHOP and coins < lastCoins then
    run.spent = run.spent + lastCoins - coins
    run.bestSpent = math.max(run.bestSpent, run.spent)
  end
  lastCoins = coins
end

local function checkAlerts()
  for _, feat in ipairs(getFeats()) do
    local key = tostring(feat.id)
    if settings.Alerts and feat.status == LOCKED and feat.need > 1
      and feat.have == feat.need - 1 and not run.alerted[key] then
      run.alerted[key] = true
      toast.text = "So close! " .. feat.name .. " " .. feat.have .. "/" .. feat.need .. ": " .. feat.unlock
      toast.untilFrame = game:GetFrameCount() + 150
      return
    end
  end
end

function mod:onUpdate()
  if not runActive then return end
  watchCoins()
  if game:GetFrameCount() % 30 == 0 then
    checkAlerts()
    updatePin()
  end
end
mod:AddCallback(ModCallbacks.MC_POST_UPDATE, mod.onUpdate)

function mod:onNewRoom()
  if not runActive then return end
  releaseControls()
  ui.open = false
  run.spent = 0
  lastCoins = Isaac.GetPlayer(0):GetNumCoins()
  local room = game:GetRoom()
  if room:GetType() == RoomType.ROOM_SHOP and room:IsFirstVisit() then run.shops = run.shops + 1 end
end
mod:AddCallback(ModCallbacks.MC_POST_NEW_ROOM, mod.onNewRoom)

local function showReminder()
  cachedAt = -100
  -- Wait for the floor name to go away first
  if settings.FloorReminder then reminderUntil = game:GetFrameCount() + 270 end
end

function mod:onNewLevel()
  if not runActive or game:GetFrameCount() == 0 then return end
  if run.hurtThisFloor then run.cleanFloors = 0 else run.cleanFloors = run.cleanFloors + 1 end
  run.hurtThisFloor = false
  showReminder()
  save()
end
mod:AddCallback(ModCallbacks.MC_POST_NEW_LEVEL, mod.onNewLevel)

local menuAdded = false
local function addSettingsMenu()
  if menuAdded or not ModConfigMenu or not ModConfigMenu.AddSetting then return end
  menuAdded = true
  local options = {
    { "FloorReminder", "Floor reminder", "Short list at the start of each floor" },
    { "Alerts", "So close messages", "Tells you when you are one step away" },
    { "MapButton", "Show on map button", "Also opens while you hold the map button" },
    { "ShowUnsure", "Show ? unlocks", "Unlocks the game won't tell mods about" },
  }
  for _, option in ipairs(options) do
    local key, label = option[1], option[2]
    ModConfigMenu.AddSetting("Achievement Helper", nil, {
      Type = ModConfigMenu.OptionType.BOOLEAN,
      CurrentSetting = function() return settings[key] end,
      Display = function() return label .. ": " .. (settings[key] and "on" or "off") end,
      OnChange = function(value)
        settings[key] = value
        cachedAt = -100
        save()
      end,
      Info = { option[3] },
    })
  end
end

function mod:onGameStarted(isContinued)
  load(isContinued)
  sources = nil
  runActive = true
  deduce()
  releaseControls()
  ui.open = false
  toast.untilFrame = -1
  lastCoins = Isaac.GetPlayer(0):GetNumCoins()
  showReminder()
  local ok, message = pcall(addSettingsMenu)
  if not ok then Isaac.DebugString("[Achievement Helper] Settings menu not added: " .. tostring(message)) end
end
mod:AddCallback(ModCallbacks.MC_POST_GAME_STARTED, mod.onGameStarted)

function mod:onGameExit()
  if not runActive then return end
  releaseControls()
  ui.open = false
  save()
  runActive = false
end
mod:AddCallback(ModCallbacks.MC_PRE_GAME_EXIT, mod.onGameExit)

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local font = Font()
font:Load("font/pftempestasevencondensed.fnt")
local LINE = 10

local box = Sprite()
box:Load("gfx/ui/unlock_predictor_box.anm2", true)
box:Play("Idle", true)

local WHITE = KColor(1, 1, 1, 1)
local GOLD = KColor(1, 0.85, 0.3, 1)
local GREEN = KColor(0.55, 1, 0.55, 1)
local GREY = KColor(0.72, 0.72, 0.76, 1)
local SHADOW = KColor(0, 0, 0, 0.9)

local function width(text) return font:GetStringWidth(text) end

local function drawText(text, x, y, color)
  font:DrawString(text, x + 1, y + 1, SHADOW, 0, false)
  font:DrawString(text, x, y, color, 0, false)
end

local function drawBox(x, y, w, h)
  box.Scale = Vector(w, h)
  box:Render(Vector(x, y))
end

local function shorten(text, limit)
  if width(text) <= limit then return text end
  while #text > 1 and width(text .. "...") > limit do text = text:sub(1, -2) end
  return text .. "..."
end

local function unlockText(entry)
  return entry.unlock .. (entry.status == UNSURE and " ?" or "")
end

--------------------------------------------------------------------------------
-- The helper window
--------------------------------------------------------------------------------

local TABS = { "This run", "All", "Boss guide", "Easy next", "Help" }

local GROUPS = {
  { "everything", "Everything left" },
  { "mine", "This character" },
  { "new", "New characters" },
  { "run", "Do it in one run" },
  { "many", "Over many runs" },
  { "floors", "New floors" },
  { "challenge", "Challenges" },
  { "donate", "Donations" },
  { "boss", "Boss unlocks" },
  { "tainted", "Tainted characters" },
  { "tboss", "Tainted boss unlocks" },
  { "big", "Big goals" },
  { "online", "Online" },
  { "marked", "Marked as done by you" },
}

local GUIDES = {
  rush = "Beat Mom before 20:00 on the clock. A door to Boss Rush opens in her room.",
  heart = "Play on Hard and beat the boss at the end of Womb II.",
  hush = "Beat Mom's Heart before 30:00 on the clock, then take the new way out to the Blue Womb.",
  isaac = "After Womb II, take the light beam up to the Cathedral.",
  satan = "After Womb II, take the trapdoor down to Sheol.",
  bluebaby = "Pick up The Polaroid after Mom. Go up to the Cathedral, beat Isaac, then go on to the Chest.",
  lamb = "Pick up The Negative after Mom. Go down to Sheol, beat Satan, then go on to the Dark Room.",
  megasatan = "Get both Key Pieces: bomb angel statues in Angel Rooms and beat the angels. "
    .. "Then open the golden gate in the first room of the Chest or Dark Room.",
  delirium = "Enter the Void through a portal. Beating Hush always gives one, other late bosses sometimes do. "
    .. "Delirium is in one of the big boss rooms.",
  mother = "Unlock A Secret Exit first (beat Hush 3 times). Downpour II: touch the white fire, enter the mirror, get "
    .. "Knife Piece 1. Mines II: press 3 yellow buttons, ride the minecart, get Knife Piece 2. "
    .. "Use the knife on the flesh door after Mausoleum II, then beat Corpse II.",
  beast = "Beat Mother once first. On Depths II beat Mom and take The Polaroid or The Negative. Teleport out: a marked "
    .. "skull on that floor hides a Fool card. Open the Strange Door in the first room, take Dad's Note, climb to Home.",
  closet = "Reach Home the same way as for The Beast. Before you sleep, use a Red Key or Cracked Key in the hallway to "
    .. "Mom's bedroom. Trinkets left in boss or treasure rooms turn into Cracked Keys on the way up.",
  greed = "Start a Greed mode run and beat Ultra Greed on the last floor.",
  greedier = "Start a Greedier mode run. Ultra Greed gets back up for a second fight.",
}

local listCache

local function hasEnemies()
  local room = game:GetRoom()
  return not room:IsClear() or room:GetAliveEnemiesCount() > 0
end

local function canBrowse()
  return not hasEnemies()
end

-- Isaac stands still while you browse, so the same buttons can move through the list
local function holdControls()
  for i = 0, game:GetNumPlayers() - 1 do
    local player = Isaac.GetPlayer(i)
    if player.ControlsEnabled then
      player.ControlsEnabled = false
      ui.frozen[i] = true
    end
  end
end

function releaseControls()
  for i in pairs(ui.frozen) do
    if i < game:GetNumPlayers() then Isaac.GetPlayer(i).ControlsEnabled = true end
  end
  ui.frozen = {}
end

-- Progress for achievements we can count, by id
local function getProgressById()
  local byId = {}
  for _, entry in ipairs(getProgress()) do byId[entry.id] = entry end
  return byId
end

local function addAchievement(list, id, progress)
  local help = DATA.help[id]
  if not help or (help[1] == "online" and not REPENTANCE_PLUS) then return end
  local status = getStatus(id)
  if status == DONE or (status == UNSURE and not settings.ShowUnsure) then return end
  local entry = progress[id]
  list[#list + 1] = {
    id = id, name = DATA.names[id], status = status, text = help[3], ease = help[2], group = help[1],
    count = entry and (entry.have .. "/" .. entry.need) or nil, closeness = entry and entry.closeness or 0,
  }
end

local function byEase(a, b)
  if a.ease ~= b.ease then return a.ease < b.ease end
  if a.status ~= b.status then return a.status == LOCKED end
  if a.closeness ~= b.closeness then return a.closeness > b.closeness end
  return a.id < b.id
end

local function buildAllList()
  local list, progress = {}, getProgressById()
  local group = GROUPS[ui.group][1]
  if group == "marked" then
    for key in pairs(manual) do
      local id = tonumber(key)
      local help = DATA.help[id]
      if help then
        list[#list + 1] = {
          id = id, name = DATA.names[id], status = DONE, text = help[3], ease = help[2], closeness = 0, marked = true,
        }
      end
    end
  elseif group == "mine" then
    local character, tainted = getCharacter()
    if character then
      for _, id in pairs((tainted and DATA.tainted or DATA.characters)[character]) do
        addAchievement(list, id, progress)
      end
    end
  else
    for id, help in pairs(DATA.help) do
      if group == "everything" or help[1] == group then addAchievement(list, id, progress) end
    end
  end
  table.sort(list, byEase)
  return list
end

local function buildEasyList()
  local list, progress = {}, getProgressById()
  for id in pairs(DATA.help) do addAchievement(list, id, progress) end
  -- Things you have already started come first
  table.sort(list, function(a, b)
    local x, y = a.ease - a.closeness * 2, b.ease - b.closeness * 2
    if x ~= y then return x < y end
    return byEase(a, b)
  end)
  while #list > 30 do table.remove(list) end
  return list
end

local function buildGuideList()
  local list = {}
  local _, tainted = getCharacter()
  for _, goal in ipairs(GOAL_ORDER) do
    if not (tainted and (goal == "heart" or goal == "greed" or goal == "closet")) then
      local missing, status, id = {}, DONE, nil
      for _, unlock in ipairs(getGoalUnlocks(goal)) do
        local s = getStatus(unlock[1])
        if s == LOCKED or (s == UNSURE and not unlock[3]) then
          missing[#missing + 1] = DATA.names[unlock[1]]
          if status ~= LOCKED then status = s end
          id = id or unlock[1]
        end
      end
      list[#list + 1] = {
        id = id, name = GOAL_NAMES[goal], status = status, text = GUIDES[goal],
        side = #missing > 0 and table.concat(missing, ", ") or "nothing new for you",
      }
    end
  end
  return list
end

local BUILDERS = { nil, buildAllList, buildGuideList, buildEasyList }

local function getList()
  if not listCache then
    listCache = BUILDERS[ui.tab]()
    ui.row = math.max(1, math.min(ui.row, #listCache))
  end
  return listCache
end

--------------------------------------------------------------------------------
-- Buttons
--------------------------------------------------------------------------------

local held = {}

-- True on the first press, then repeatedly while the button is held
local function pressed(action, repeats)
  for i = 0, game:GetNumPlayers() - 1 do
    if Input.IsActionPressed(action, Isaac.GetPlayer(i).ControllerIndex) then
      held[action] = (held[action] or 0) + 1
      local count = held[action]
      return count == 1 or (repeats and count > 20 and count % 5 == 0)
    end
  end
  held[action] = 0
  return false
end

local function afterMarking()
  deduce()
  listCache = nil
  cachedAt = -100
  save()
end

local function handleInput()
  if not canBrowse() then
    releaseControls()
    ui.tab = 1
    listCache = nil
    return
  end
  holdControls()
  local tabBefore = ui.tab
  local tab = tabBefore
  if pressed(ButtonAction.ACTION_SHOOTRIGHT) then tab = tab % #TABS + 1 end
  if pressed(ButtonAction.ACTION_SHOOTLEFT) then tab = (tab - 2) % #TABS + 1 end
  if tab ~= ui.tab then
    ui.tab, ui.row, listCache = tab, 1, nil
    cachedAt = -100
  end
  local groupStep = 0
  if pressed(ButtonAction.ACTION_RIGHT) then groupStep = 1 end
  if pressed(ButtonAction.ACTION_LEFT) then groupStep = -1 end
  local rowStep = 0
  local up, moveUp = pressed(ButtonAction.ACTION_SHOOTUP, true), pressed(ButtonAction.ACTION_UP, true)
  local down, moveDown = pressed(ButtonAction.ACTION_SHOOTDOWN, true), pressed(ButtonAction.ACTION_DOWN, true)
  if up or moveUp then rowStep = -1 elseif down or moveDown then rowStep = 1 end
  local pin = pressed(ButtonAction.ACTION_ITEM)
  local mark, markAll = pressed(ButtonAction.ACTION_BOMB), pressed(ButtonAction.ACTION_PILLCARD)
  if tab ~= tabBefore or groupStep ~= 0 or rowStep ~= 0 then ui.confirm = false end
  if ui.tab == 1 or ui.tab == #TABS then return end

  if ui.tab == 2 and groupStep ~= 0 then
    -- Skip the online group on versions without online play
    repeat ui.group = (ui.group - 1 + groupStep) % #GROUPS + 1
    until GROUPS[ui.group][1] ~= "online" or REPENTANCE_PLUS
    ui.row, listCache = 1, nil
  end
  local list = getList()
  if #list == 0 then return end
  if rowStep ~= 0 then ui.row = (ui.row - 1 + rowStep) % #list + 1 end
  local selected = list[ui.row]
  if mark and selected.id and (selected.marked or selected.status == UNSURE) then
    manual[tostring(selected.id)] = not selected.marked and true or nil
    ui.confirm = false
    afterMarking()
    return
  end
  if markAll and ui.tab == 2 and GROUPS[ui.group][1] ~= "marked" then
    -- Asks once more, because it can be hundreds at a time
    if ui.confirm then
      for _, entry in ipairs(list) do
        if entry.status == UNSURE then manual[tostring(entry.id)] = true end
      end
      ui.confirm = false
      afterMarking()
      return
    end
    ui.confirm = true
  end
  if pin and selected.id and not selected.marked then
    settings.Pinned = settings.Pinned ~= selected.id and selected.id or 0
    save()
  end
end

--------------------------------------------------------------------------------
-- Drawing the window
--------------------------------------------------------------------------------

local MAX_WIDTH = 400
local MAX_GOALS = 12
local MAX_PROGRESS = 5
local LIST_ROWS = 12
local DETAIL_LINES = 5

local function wrap(text, limit, maxLines)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    local try = line == "" and word or line .. " " .. word
    if width(try) > limit and line ~= "" then
      lines[#lines + 1] = line
      line = word
    else
      line = try
    end
  end
  lines[#lines + 1] = line
  while #lines > maxLines do
    lines[maxLines] = shorten(lines[maxLines] .. " " .. table.remove(lines, maxLines + 1) .. " ", limit)
  end
  return lines
end

local function drawColumns(x, y, w, left, middle, right, highlight, unsure)
  drawText(shorten(left, w * 0.36), x + 6, y, highlight and WHITE or GREY)
  drawText(shorten(middle, w * 0.40), x + 6 + w * 0.38, y, unsure and GREY or GREEN)
  drawText(right, x + w - 6 - width(right), y, highlight and GOLD or GREY)
end

local function drawThisRun(x, y, w)
  refresh()
  local problem = getRunProblem()
  drawText("THIS RUN CAN STILL UNLOCK", x + 6, y, GOLD)
  y = y + LINE
  if #cachedGoals == 0 then
    drawText(problem or "Nothing new from bosses with this character", x + 6, y, GREY)
    y = y + LINE
  end
  for i = 1, math.min(MAX_GOALS, #cachedGoals) do
    local g = cachedGoals[i]
    drawColumns(x, y, w, g.name, unlockText(g), g.info, g.next, g.status == UNSURE)
    y = y + LINE
  end
  y = y + 3
  drawText("PROGRESS", x + 6, y, GOLD)
  y = y + LINE
  if #cachedProgress == 0 then drawText("Nothing in progress yet", x + 6, y, GREY) end
  for i = 1, math.min(MAX_PROGRESS, #cachedProgress) do
    local f = cachedProgress[i]
    drawColumns(x, y, w, f.name, unlockText(f), f.have .. "/" .. f.need, f.closeness >= 0.5, f.status == UNSURE)
    y = y + LINE
  end
end

local STATUS_TEXT = {
  [LOCKED] = "You don't have this yet",
  [UNSURE] = "Do you have this one? Press E if yes",
  [DONE] = "You have everything from this one",
}

local function drawList(x, y, w)
  local list = getList()
  if ui.tab == 2 then
    local title = "< " .. GROUPS[ui.group][2] .. " >"
    drawText(title, x + 6, y, GOLD)
    local count = #list .. (GROUPS[ui.group][1] == "marked" and " marked" or " left")
    drawText(count, x + w - 6 - width(count), y, GREY)
  elseif ui.tab == 3 then
    drawText("HOW TO REACH EACH BOSS", x + 6, y, GOLD)
  else
    drawText("EASIEST ONES TO GET NEXT", x + 6, y, GOLD)
  end
  y = y + LINE + 1
  if #list == 0 then
    drawText(ui.tab == 2 and GROUPS[ui.group][1] == "marked" and "You haven't marked anything" or "Nothing left here. Nice!",
      x + 6, y, GREEN)
    return
  end

  local first = math.max(1, math.min(ui.row - LIST_ROWS // 2, #list - LIST_ROWS + 1))
  for i = first, math.min(#list, first + LIST_ROWS - 1) do
    local entry = list[i]
    local rowY = y + (i - first) * LINE
    local selected = i == ui.row
    local name = (entry.id and settings.Pinned == entry.id and "* " or "") .. entry.name
      .. (entry.status == UNSURE and ui.tab ~= 3 and " ?" or "")
    local side = entry.side or ((entry.count and entry.count .. "  " or "") .. entry.text)
    if selected then drawText(">", x + 5, rowY, GOLD) end
    drawText(shorten(name, w * 0.36), x + 13, rowY, selected and WHITE or GREY)
    drawText(shorten(side, w * 0.58), x + w * 0.40, rowY, entry.status == LOCKED and GREEN or GREY)
  end

  -- Full text of the selected one
  local entry = list[ui.row]
  local detailY = y + LIST_ROWS * LINE + 3
  drawText(shorten(entry.name .. (entry.count and "  " .. entry.count or ""), w * 0.42), x + 6, detailY, WHITE)
  local status = entry.marked and "Press E to bring it back" or STATUS_TEXT[entry.status]
  drawText(shorten(status, w * 0.54), x + w - 6 - width(shorten(status, w * 0.54)), detailY,
    entry.status == LOCKED and GREEN or GREY)
  for i, line in ipairs(wrap(entry.text, w - 12, DETAIL_LINES)) do
    drawText(line, x + 6, detailY + i * LINE, GOLD)
  end
end

local HELP = {
  { "BUTTONS" },
  { "U", "Open or close this window" },
  { "Left / Right arrow", "Change tab" },
  { "Up / Down arrow", "Move through the list" },
  { "A / D", "Change group in the All tab" },
  { "Space", "Pin: keeps it on screen while you play" },
  { "E", "I already have this one, hide it" },
  { "Q, then Q again", "I already have every ? in this group" },
  { "SIGNS" },
  { "?", "The game doesn't tell mods if you have it" },
  { "2/3", "You did 2 of the 3 things you need" },
  { "5:30 left", "Time left to reach that boss" },
  { "*", "This one is pinned" },
  { "GOOD TO KNOW" },
  { "Too many ?", "All tab, Everything left, press Q twice" },
  { "Hid one by mistake", "All tab, last group, press E on it" },
  { "Enemies in the room", "Only the first tab works" },
}

local function drawHelp(x, y, w)
  for _, line in ipairs(HELP) do
    if line[2] then
      drawText(line[1], x + 12, y, WHITE)
      drawText(shorten(line[2], w * 0.66), x + w * 0.33, y, GREY)
    else
      y = y + 3
      drawText(line[1], x + 6, y, GOLD)
    end
    y = y + LINE
  end
end

local function drawHelper(quickLook)
  local screenWidth, screenHeight = Isaac.GetScreenWidth(), Isaac.GetScreenHeight()
  local w = math.min(MAX_WIDTH, screenWidth - 16)
  local h = 230
  local x = math.floor((screenWidth - w) / 2)
  local y = math.max(2, math.floor((screenHeight - h) / 2))
  drawBox(x, y, w, h)

  local browsing = not quickLook and canBrowse()
  local tab = browsing and ui.tab or 1
  local tabX = x + 6
  for i, name in ipairs(TABS) do
    local label = i == tab and "[" .. name .. "]" or name
    drawText(label, tabX, y + 2, i == tab and WHITE or GREY)
    tabX = tabX + width(label) + 14
  end
  if tab == 1 then
    drawThisRun(x, y + 15, w)
  elseif tab == #TABS then
    drawHelp(x, y + 13, w)
  else
    drawList(x, y + 15, w)
  end

  local hint = "Left/Right arrow: tabs    U: close" .. (tab == 1 and "    New here? Open the Help tab" or "")
  if not browsing then
    hint = "Clear the room to use the other tabs"
  elseif tab == 2 then
    hint = ui.confirm and "Press Q again: I already have every ? in this group"
      or "Arrows: move   A/D: group   Space: pin   E: I have it   Q: I have all   U: close"
  elseif tab == 3 or tab == 4 then
    hint = "Arrows: move    Space: pin    E: I have it    U: close"
  end
  drawText(shorten(hint, w - 12), x + 6, y + h - 12, GREY)
end

--------------------------------------------------------------------------------
-- Pinned achievement
--------------------------------------------------------------------------------

local pinText = ""

function updatePin()
  local id = settings.Pinned
  local help = DATA.help[id]
  if not help then
    pinText = ""
    return
  end
  if getStatus(id) == DONE then
    settings.Pinned, pinText = 0, ""
    toast.text = "Done: " .. DATA.names[id] .. "!"
    toast.untilFrame = game:GetFrameCount() + 150
    save()
    return
  end
  local entry = getProgressById()[id]
  pinText = DATA.names[id] .. (entry and " " .. entry.have .. "/" .. entry.need or "") .. ": " .. help[3]
end

local function drawPin()
  if settings.Pinned == 0 or ui.open then return end
  if pinText == "" then updatePin() end
  if pinText == "" then return end
  local text = shorten(pinText, Isaac.GetScreenWidth() - 150)
  drawText(text, math.floor((Isaac.GetScreenWidth() - width(text)) / 2), Isaac.GetScreenHeight() - 14, GREY)
end

local function drawReminder()
  refresh()
  local lines = {}
  for i = 1, math.min(3, #cachedGoals) do
    local g = cachedGoals[i]
    lines[i] = g.name .. ": " .. unlockText(g) .. (g.info ~= "" and " (" .. g.info .. ")" or "")
  end
  if #lines == 0 then return end
  local wide = width("You can unlock (press U for all)")
  for i, line in ipairs(lines) do
    lines[i] = shorten(line, 260)
    wide = math.max(wide, width(lines[i]))
  end
  local height = (#lines + 1) * LINE + 6
  local x = math.floor((Isaac.GetScreenWidth() - wide) / 2)
  local y = Isaac.GetScreenHeight() - height - 18
  drawBox(x - 5, y - 2, wide + 10, height)
  drawText("You can unlock (press U for all)", x, y, GOLD)
  for i, line in ipairs(lines) do drawText(line, x, y + i * LINE, WHITE) end
end

local function holdingMap()
  for i = 0, game:GetNumPlayers() - 1 do
    if Input.IsActionPressed(ButtonAction.ACTION_MAP, Isaac.GetPlayer(i).ControllerIndex) then return true end
  end
  return false
end

function mod:onRender()
  if not runActive or game:IsPaused() then return end
  if Input.IsButtonTriggered(TOGGLE_KEY, 0) then
    ui.open = not ui.open
    cachedAt = -100
    listCache = nil
    if ui.open then deduce() else releaseControls() end
  end
  if not game:GetHUD():IsVisible() then return end
  if ui.open then handleInput() end

  local now = game:GetFrameCount()
  drawPin()
  if ui.open then
    drawHelper()
  elseif settings.MapButton and holdingMap() then
    drawHelper(true)
  elseif now < toast.untilFrame then
    local text = shorten(toast.text, Isaac.GetScreenWidth() - 40)
    local x = math.floor((Isaac.GetScreenWidth() - width(text)) / 2)
    local y = Isaac.GetScreenHeight() - 40
    drawBox(x - 5, y - 2, width(text) + 10, LINE + 5)
    drawText(text, x, y, GOLD)
  elseif now < reminderUntil and now > reminderUntil - 180 then
    drawReminder()
  end
end
mod:AddCallback(ModCallbacks.MC_POST_RENDER, mod.onRender)
