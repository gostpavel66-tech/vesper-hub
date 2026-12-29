-- Vesper's Universal Silent Aim + Hitbox Expander + ESP (fixed + world ESP/prediction)
-- Works on most executors (Synapse/Krnl/Fluxus/Script-Ware etc.)

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local Camera = Workspace.CurrentCamera
local LocalPlayer = Players.LocalPlayer

Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    Camera = Workspace.CurrentCamera or Camera
end)

local Settings = {
    SilentAim = false,
    TeamCheck = true,
    AimPart = "Head",
    FOV = 150,
    ShowFOV = true,

    ESP = false,
    ESPBoxes = true,
    ESPNames = true,
    ESPHealth = true,
    ESPDistance = true,

    VehicleESP = false,
    DroneESP = false,
    MissileESP = false,
    VehiclePrediction = false, -- shows where vehicles/drones are about to go
    MissilePrediction = false, -- shows missile path
    PredictionTime = 2,

    HitboxExpander = false,
    HitboxSize = 2, -- multiplier (1-10)
    HitboxTransparency = 0.7,

    DroneHitboxExpander = false,
    DroneHitboxSize = 4,
    DroneHitboxTransparency = 0.6
}

local FOVCircle = nil
local ESPObjects = {}

local OriginalHitboxSizes = {}
local OriginalDroneParts = {} -- [BasePart] = {Size=Vector3, Transparency=number, CanCollide=bool}

local CachedTarget = nil
local CachedTargetPart = nil

local VehicleModels = {}
local DroneModels = {}
local MissileParts = {}

local VehicleESPObjects = {}
local DroneESPObjects = {}
local MissileESPObjects = {}

local ModelSizeCache = {}

local VEHICLE_NAME_HINTS = { "vehicle", "car", "tank", "plane", "heli", "helicopter", "jet", "boat", "ship", "apc", "truck", "van", "bike", "jeep", "humvee" }
local DRONE_NAME_HINTS = { "drone", "uav", "quadcopter", "ucav" } -- catches "D-2 Bomber drone" etc.
local MISSILE_NAME_HINTS = { "missile", "rocket", "projectile", "shell", "bomb", "grenade", "rpg", "warhead", "torpedo" }

local function getCamera()
    local cam = Workspace.CurrentCamera
    if cam then
        Camera = cam
    end
    return Camera
end

local function isAlive(plr)
    local char = plr.Character
    if not char then return false end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    return hum and root and hum.Health > 0
end

local function isEnemy(plr)
    if plr == LocalPlayer then return false end
    if not Settings.TeamCheck then return true end
    if LocalPlayer.Team == nil or plr.Team == nil then return true end
    return plr.Team ~= LocalPlayer.Team
end

local function getAimPart(char)
    return char:FindFirstChild(Settings.AimPart)
        or char:FindFirstChild("Head")
        or char:FindFirstChild("HumanoidRootPart")
end

local function worldToScreen(pos)
    local cam = getCamera()
    if not cam then
        return Vector2.new(-1000, -1000), false, 0
    end
    local screenPos, onScreen = cam:WorldToViewportPoint(pos)
    return Vector2.new(screenPos.X, screenPos.Y), onScreen, screenPos.Z
end

local function nameHasAny(name, patterns)
    local lower = string.lower(tostring(name))
    for _, p in ipairs(patterns) do
        if string.find(lower, p, 1, true) then
            return true
        end
    end
    return false
end

local function isPlayerCharacterModel(model)
    if not model or not model:IsA("Model") then return false end
    return Players:GetPlayerFromCharacter(model) ~= nil
end

local function isLocalPlayersModel(model)
    local char = LocalPlayer.Character
    if not char then return false end
    if model == char or model:IsDescendantOf(char) then return true end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if hum and hum.SeatPart and hum.SeatPart:IsDescendantOf(model) then return true end
    return false
end

local function getClosestTarget()
    local closest = nil
    local shortest = Settings.FOV
    local mousePos = UserInputService:GetMouseLocation()

    for _, plr in ipairs(Players:GetPlayers()) do
        if isEnemy(plr) and isAlive(plr) then
            local char = plr.Character
            local part = char and getAimPart(char)
            if part then
                local screenPos, onScreen = worldToScreen(part.Position)
                if onScreen then
                    local dist = (screenPos - mousePos).Magnitude
                    if dist < shortest then
                        shortest = dist
                        closest = plr
                    end
                end
            end
        end
    end

    return closest
end

local function refreshTargetCache()
    if not Settings.SilentAim then
        CachedTarget = nil
        CachedTargetPart = nil
        return
    end

    CachedTarget = getClosestTarget()
    if CachedTarget and CachedTarget.Character then
        CachedTargetPart = getAimPart(CachedTarget.Character)
    else
        CachedTargetPart = nil
    end
end

-- FOV Circle
local function setupFOV()
    local ok, err = pcall(function()
        FOVCircle = Drawing.new("Circle")
        FOVCircle.Thickness = 2
        FOVCircle.NumSides = 64
        FOVCircle.Radius = Settings.FOV
        FOVCircle.Filled = false
        FOVCircle.Transparency = 1
        FOVCircle.Color = Color3.fromRGB(255, 80, 80)
        FOVCircle.Visible = false
    end)
    if not ok then
        FOVCircle = nil
        warn("[Vesper] Drawing API not available for FOV circle: " .. tostring(err))
    end
end

setupFOV()

-- Player ESP
local function createESP(plr)
    if ESPObjects[plr] then return end
    local objects = {}

    local ok = pcall(function()
        objects.Box = Drawing.new("Square")
        objects.Box.Thickness = 1
        objects.Box.Filled = false
        objects.Box.Transparency = 1
        objects.Box.Color = Color3.fromRGB(255, 60, 60)
        objects.Box.Visible = false

        objects.Name = Drawing.new("Text")
        objects.Name.Size = 14
        objects.Name.Center = true
        objects.Name.Outline = true
        objects.Name.Color = Color3.fromRGB(255, 255, 255)
        objects.Name.Visible = false

        objects.Health = Drawing.new("Text")
        objects.Health.Size = 13
        objects.Health.Center = false
        objects.Health.Outline = true
        objects.Health.Color = Color3.fromRGB(80, 255, 120)
        objects.Health.Visible = false

        objects.Distance = Drawing.new("Text")
        objects.Distance.Size = 13
        objects.Distance.Center = true
        objects.Distance.Outline = true
        objects.Distance.Color = Color3.fromRGB(255, 255, 120)
        objects.Distance.Visible = false
    end)

    if ok then
        ESPObjects[plr] = objects
    end
end

local function removeESP(plr)
    local objects = ESPObjects[plr]
    if not objects then return end
    for _, obj in pairs(objects) do
        pcall(function() obj:Remove() end)
    end
    ESPObjects[plr] = nil
end

local function hideESP(objects)
    if not objects then return end
    for _, obj in pairs(objects) do
        pcall(function() obj.Visible = false end)
    end
end

for _, plr in ipairs(Players:GetPlayers()) do
    if plr ~= LocalPlayer then
        createESP(plr)
    end
end

Players.PlayerAdded:Connect(function(plr)
    if plr ~= LocalPlayer then
        createESP(plr)
    end
end)

Players.PlayerRemoving:Connect(function(plr)
    removeESP(plr)
end)

-- World ESP helpers (vehicles/drones/missiles)
local function getModelPrimary(model)
    if not model or not model:IsA("Model") then return nil end
    if model.PrimaryPart then return model.PrimaryPart end
    local hrp = model:FindFirstChild("HumanoidRootPart", true)
    if hrp and hrp:IsA("BasePart") then return hrp end
    local seat = model:FindFirstChildOfClass("VehicleSeat")
    if seat then return seat end
    local engine = model:FindFirstChild("Engine", true)
    if engine and engine:IsA("BasePart") then return engine end
    local body = model:FindFirstChild("Body", true)
    if body and body:IsA("BasePart") then return body end
    return model:FindFirstChildWhichIsA("BasePart")
end

local function getCachedModelSize(model)
    local cached = ModelSizeCache[model]
    if cached then return cached end

    local size = nil
    pcall(function()
        local _, s = model:GetBoundingBox()
        if typeof(s) == "Vector3" and s.Magnitude > 0.5 then
            size = s
        end
    end)

    if not size then
        local primary = getModelPrimary(model)
        if primary then
            size = primary.Size
        end
    end

    if not size or size.Magnitude < 0.5 then
        size = Vector3.new(6, 4, 10)
    end

    ModelSizeCache[model] = size
    return size
end

local function get2DBox(cf, size)
    local hx, hy, hz = size.X / 2, size.Y / 2, size.Z / 2
    local corners = {
        (cf * CFrame.new(hx, hy, hz)).Position,
        (cf * CFrame.new(hx, hy, -hz)).Position,
        (cf * CFrame.new(hx, -hy, hz)).Position,
        (cf * CFrame.new(hx, -hy, -hz)).Position,
        (cf * CFrame.new(-hx, hy, hz)).Position,
        (cf * CFrame.new(-hx, hy, -hz)).Position,
        (cf * CFrame.new(-hx, -hy, hz)).Position,
        (cf * CFrame.new(-hx, -hy, -hz)).Position,
    }

    local minX, minY = math.huge, math.huge
    local maxX, maxY = -math.huge, -math.huge
    local anyOnScreen = false

    for _, corner in ipairs(corners) do
        local sp, onScreen = worldToScreen(corner)
        if onScreen then
            anyOnScreen = true
        end
        if sp.X < minX then minX = sp.X end
        if sp.Y < minY then minY = sp.Y end
        if sp.X > maxX then maxX = sp.X end
        if sp.Y > maxY then maxY = sp.Y end
    end

    if not anyOnScreen then return nil, nil end
    return Vector2.new(minX, minY), Vector2.new(math.max(1, maxX - minX), math.max(1, maxY - minY))
end

local function getVelocity(part)
    if not part then return Vector3.zero end
    local ok, vel = pcall(function() return part.AssemblyLinearVelocity end)
    if ok and typeof(vel) == "Vector3" then return vel end
    local ok2, vel2 = pcall(function() return part.Velocity end)
    if ok2 and typeof(vel2) == "Vector3" then return vel2 end
    return Vector3.zero
end

local function createWorldESP(color)
    local objects = {}
    local ok = pcall(function()
        objects.Box = Drawing.new("Square")
        objects.Box.Thickness = 1
        objects.Box.Filled = false
        objects.Box.Transparency = 1
        objects.Box.Color = color
        objects.Box.Visible = false

        objects.Name = Drawing.new("Text")
        objects.Name.Size = 13
        objects.Name.Center = true
        objects.Name.Outline = true
        objects.Name.Color = color
        objects.Name.Visible = false

        objects.Distance = Drawing.new("Text")
        objects.Distance.Size = 12
        objects.Distance.Center = true
        objects.Distance.Outline = true
        objects.Distance.Color = Color3.fromRGB(225, 225, 225)
        objects.Distance.Visible = false

        objects.PredLine = Drawing.new("Line")
        objects.PredLine.Thickness = 1.5
        objects.PredLine.Transparency = 1
        objects.PredLine.Color = color
        objects.PredLine.Visible = false

        objects.PredDot = Drawing.new("Circle")
        objects.PredDot.Radius = 4
        objects.PredDot.Filled = true
        objects.PredDot.Transparency = 1
        objects.PredDot.NumSides = 20
        objects.PredDot.Color = color
        objects.PredDot.Visible = false

        objects.PredText = Drawing.new("Text")
        objects.PredText.Size = 12
        objects.PredText.Center = true
        objects.PredText.Outline = true
        objects.PredText.Color = color
        objects.PredText.Visible = false
    end)
    if ok then return objects end
    return nil
end

local function createMissileESP()
    local objects = {}
    local ok = pcall(function()
        objects.Name = Drawing.new("Text")
        objects.Name.Size = 12
        objects.Name.Center = true
        objects.Name.Outline = true
        objects.Name.Color = Color3.fromRGB(255, 160, 60)
        objects.Name.Visible = false

        objects.PredLine = Drawing.new("Line")
        objects.PredLine.Thickness = 1.5
        objects.PredLine.Transparency = 1
        objects.PredLine.Color = Color3.fromRGB(255, 100, 40)
        objects.PredLine.Visible = false

        objects.PredDot = Drawing.new("Circle")
        objects.PredDot.Radius = 4
        objects.PredDot.Filled = true
        objects.PredDot.Transparency = 1
        objects.PredDot.NumSides = 20
        objects.PredDot.Color = Color3.fromRGB(255, 80, 40)
        objects.PredDot.Visible = false

        objects.PredText = Drawing.new("Text")
        objects.PredText.Size = 12
        objects.PredText.Center = true
        objects.PredText.Outline = true
        objects.PredText.Color = Color3.fromRGB(255, 170, 70)
        objects.PredText.Visible = false
    end)
    if ok then return objects end
    return nil
end

local function syncModelESPObjects(trackedSet, objectsTable, color)
    for model, objects in pairs(objectsTable) do
        if not trackedSet[model] or not model.Parent then
            hideESP(objects)
            for _, obj in pairs(objects) do
                pcall(function() obj:Remove() end)
            end
            objectsTable[model] = nil
            ModelSizeCache[model] = nil
        end
    end

    for model, _ in pairs(trackedSet) do
        if not objectsTable[model] and model.Parent then
            local objects = createWorldESP(color)
            if objects then
                objectsTable[model] = objects
            end
        end
    end
end

local function syncMissileESPObjects()
    for part, objects in pairs(MissileESPObjects) do
        if not MissileParts[part] or not part.Parent then
            hideESP(objects)
            for _, obj in pairs(objects) do
                pcall(function() obj:Remove() end)
            end
            MissileESPObjects[part] = nil
        end
    end

    for part, _ in pairs(MissileParts) do
        if not MissileESPObjects[part] and part.Parent then
            local objects = createMissileESP()
            if objects then
                MissileESPObjects[part] = objects
            end
        end
    end
end

local function refreshWorldObjects()
    local newVehicles = {}
    local newDrones = {}
    local newMissiles = {}

    local function addVehicle(model)
        if typeof(model) == "Instance" and model:IsA("Model") and not isPlayerCharacterModel(model) then
            newVehicles[model] = true
        end
    end

    local function addDrone(model)
        if typeof(model) == "Instance" and model:IsA("Model") and not isPlayerCharacterModel(model) then
            newDrones[model] = true
        end
    end

    local function addMissile(inst)
        if typeof(inst) == "Instance" and inst:IsA("BasePart") then
            local charModel = inst:FindFirstAncestorOfClass("Model")
            if charModel and isPlayerCharacterModel(charModel) then return end
            newMissiles[inst] = true
        end
    end

    local vehicleContainerNames = {
        "Vehicles", "Vehicle", "Cars", "CarSpawn", "SpawnedVehicles", "Aircraft", "Planes",
        "Helicopters", "Boats", "Tanks", "Units", "LandVehicles", "AirVehicles", "ActiveVehicles"
    }
    local droneContainerNames = { "Drones", "Drone", "UAVs", "UAV", "DroneFolder", "ActiveDrones", "DeployedDrones" }
    local missileContainerNames = { "Missiles", "Projectiles", "Rockets", "Ammo", "Munitions", "Shells" }

    for _, n in ipairs(vehicleContainerNames) do
        local f = Workspace:FindFirstChild(n)
        if f then
            for _, child in ipairs(f:GetChildren()) do
                if child:IsA("Model") then
                    addVehicle(child)
                end
            end
        end
    end

    for _, n in ipairs(droneContainerNames) do
        local f = Workspace:FindFirstChild(n)
        if f then
            for _, child in ipairs(f:GetChildren()) do
                if child:IsA("Model") then
                    addDrone(child)
                end
            end
        end
    end

    for _, n in ipairs(missileContainerNames) do
        local f = Workspace:FindFirstChild(n)
        if f then
            for _, child in ipairs(f:GetDescendants()) do
                if child:IsA("BasePart") then
                    addMissile(child)
                end
            end
        end
    end

    -- Broad pass: catches drone models named like "D-2 Bomber drone" no matter where they spawn
    for _, inst in ipairs(Workspace:GetDescendants()) do
        if inst:IsA("Model") and not isPlayerCharacterModel(inst) then
            local lname = string.lower(inst.Name)
            if nameHasAny(lname, DRONE_NAME_HINTS) then
                addDrone(inst)
            elseif nameHasAny(lname, VEHICLE_NAME_HINTS) or inst:FindFirstChildOfClass("VehicleSeat") ~= nil then
                if not newDrones[inst] then
                    addVehicle(inst)
                end
            end
        elseif inst:IsA("BasePart") then
            local lname = string.lower(inst.Name)
            if nameHasAny(lname, MISSILE_NAME_HINTS) then
                addMissile(inst)
            end
        end
    end

    -- Drones take priority over vehicle classification
    for model, _ in pairs(newDrones) do
        newVehicles[model] = nil
    end

    VehicleModels = newVehicles
    DroneModels = newDrones
    MissileParts = newMissiles
end

local function renderModelESP(model, objects, espEnabled, predictionEnabled, label, color)
    local showAnything = espEnabled or predictionEnabled
    if not showAnything or not model or not model.Parent then
        hideESP(objects)
        return
    end

    local primary = getModelPrimary(model)
    if not primary then
        hideESP(objects)
        return
    end

    local cf = nil
    pcall(function()
        cf = model:GetPivot()
    end)
    if not cf then
        cf = primary.CFrame
    end

    local primaryPos = primary.Position
    local screenPos, onScreen = worldToScreen(primaryPos)

    local localRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    local dist = 0
    if localRoot then
        dist = math.floor((localRoot.Position - primaryPos).Magnitude)
    end

    if espEnabled then
        local size = getCachedModelSize(model)
        local boxPos, boxSize = get2DBox(cf, size)
        if boxPos and onScreen then
            if objects.Box then
                objects.Box.Visible = true
                objects.Box.Position = boxPos
                objects.Box.Size = boxSize
                objects.Box.Color = color
            end
            if objects.Name then
                objects.Name.Visible = true
                objects.Name.Text = label .. ": " .. model.Name
                objects.Name.Position = Vector2.new(screenPos.X, boxPos.Y - 15)
                objects.Name.Color = color
            end
            if objects.Distance then
                objects.Distance.Visible = true
                objects.Distance.Text = tostring(dist) .. " studs"
                objects.Distance.Position = Vector2.new(screenPos.X, boxPos.Y + boxSize.Y + 2)
            end
        else
            if objects.Box then objects.Box.Visible = false end
            if objects.Name then objects.Name.Visible = false end
            if objects.Distance then objects.Distance.Visible = false end
        end
    else
        if objects.Box then objects.Box.Visible = false end
        if objects.Name then objects.Name.Visible = false end
        if objects.Distance then objects.Distance.Visible = false end
    end

    local vel = getVelocity(primary)
    local speed = vel.Magnitude
    if predictionEnabled and speed > 1 and onScreen then
        local predPos = primaryPos + (vel * Settings.PredictionTime)
        local predScreen, predOnScreen = worldToScreen(predPos)
        if predOnScreen then
            if objects.PredLine then
                objects.PredLine.Visible = true
                objects.PredLine.From = screenPos
                objects.PredLine.To = predScreen
                objects.PredLine.Color = color
            end
            if objects.PredDot then
                objects.PredDot.Visible = true
                objects.PredDot.Position = predScreen
                objects.PredDot.Color = color
            end
            if objects.PredText then
                objects.PredText.Visible = true
                objects.PredText.Text = string.format("PRED %.0fu/s (%.1fs)", speed, Settings.PredictionTime)
                objects.PredText.Position = Vector2.new(predScreen.X, predScreen.Y - 14)
                objects.PredText.Color = color
            end
        else
            if objects.PredLine then objects.PredLine.Visible = false end
            if objects.PredDot then objects.PredDot.Visible = false end
            if objects.PredText then objects.PredText.Visible = false end
        end
    else
        if objects.PredLine then objects.PredLine.Visible = false end
        if objects.PredDot then objects.PredDot.Visible = false end
        if objects.PredText then objects.PredText.Visible = false end
    end
end

local function renderMissileESP(part, objects)
    local showAnything = Settings.MissileESP or Settings.MissilePrediction
    if not showAnything or not part or not part.Parent then
        hideESP(objects)
        return
    end

    local pos = part.Position
    local screenPos, onScreen = worldToScreen(pos)
    local vel = getVelocity(part)
    local speed = vel.Magnitude

    local localRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
    local dist = 0
    if localRoot then
        dist = math.floor((localRoot.Position - pos).Magnitude)
    end

    if Settings.MissileESP and onScreen then
        if objects.Name then
            objects.Name.Visible = true
            objects.Name.Text = "[MISSILE] " .. part.Name .. " (" .. tostring(dist) .. " studs)"
            objects.Name.Position = Vector2.new(screenPos.X, screenPos.Y - 14)
        end
    else
        if objects.Name then objects.Name.Visible = false end
    end

    if Settings.MissilePrediction and speed > 5 and onScreen then
        local predPos = pos + (vel * Settings.PredictionTime)
        local predScreen, predOnScreen = worldToScreen(predPos)
        if predOnScreen then
            if objects.PredLine then
                objects.PredLine.Visible = true
                objects.PredLine.From = screenPos
                objects.PredLine.To = predScreen
            end
            if objects.PredDot then
                objects.PredDot.Visible = true
                objects.PredDot.Position = predScreen
            end
            if objects.PredText then
                objects.PredText.Visible = true
                objects.PredText.Text = string.format("MISSILE PATH %.0fu/s (%.1fs)", speed, Settings.PredictionTime)
                objects.PredText.Position = Vector2.new(predScreen.X, predScreen.Y - 14)
            end
        else
            if objects.PredLine then objects.PredLine.Visible = false end
            if objects.PredDot then objects.PredDot.Visible = false end
            if objects.PredText then objects.PredText.Visible = false end
        end
    else
        if objects.PredLine then objects.PredLine.Visible = false end
        if objects.PredDot then objects.PredDot.Visible = false end
        if objects.PredText then objects.PredText.Visible = false end
    end
end

-- Hitbox Expander (players)
local function getBaseSize()
    return Vector3.new(2, 2, 1)
end

local function applyHitbox(char, multiplier)
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if not hrp then return end

    if not OriginalHitboxSizes[hrp] then
        OriginalHitboxSizes[hrp] = hrp.Size
    end

    local base = getBaseSize()
    local wantedSize = Vector3.new(base.X * multiplier, base.Y * multiplier, base.Z * multiplier)

    if hrp.Size ~= wantedSize then
        hrp.Size = wantedSize
    end
    if hrp.Transparency ~= Settings.HitboxTransparency then
        hrp.Transparency = Settings.HitboxTransparency
    end
    if hrp.CanCollide ~= false then
        hrp.CanCollide = false
    end
    pcall(function()
        hrp.Massless = true
    end)
end

local function resetHitbox(char)
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp then return end

    local original = OriginalHitboxSizes[hrp]
    if original then
        pcall(function()
            hrp.Size = original
        end)
        OriginalHitboxSizes[hrp] = nil
    end

    pcall(function()
        hrp.Transparency = 1
        hrp.CanCollide = false
    end)
end

local function resetAllHitboxes()
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and plr.Character then
            pcall(resetHitbox, plr.Character)
        end
    end
end

-- Hitbox Expander (drones / drone hitboxes in-game)
local function getDroneHitboxParts(model)
    local parts = {}
    local seen = {}

    local function add(part)
        if part and part:IsA("BasePart") and not seen[part] then
            seen[part] = true
            table.insert(parts, part)
        end
    end

    local hitboxNameHints = { "hitbox", "hurtbox", "collision", "collider", "targetbox", "target", "weakpoint", "weak", "root" }

    -- Grab actual hitbox/collision parts inside the drone model
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("BasePart") then
            local lname = string.lower(d.Name)
            for _, hint in ipairs(hitboxNameHints) do
                if string.find(lname, hint, 1, true) then
                    add(d)
                    break
                end
            end
        end
    end

    -- Common explicit names (some games use these exact names)
    add(model:FindFirstChild("HumanoidRootPart", true))
    add(model:FindFirstChild("Hitbox", true))
    add(model:FindFirstChild("HitBox", true))
    add(model:FindFirstChild("Body", true))
    add(model:FindFirstChild("Core", true))
    add(model:FindFirstChild("Main", true))
    add(model:FindFirstChild("Root", true))

    -- Fallback: if no hitbox-named parts exist, use the model's primary/root part
    if #parts == 0 then
        add(getModelPrimary(model))
    end

    return parts
end

local function applyDroneHitbox(model, multiplier)
    local parts = getDroneHitboxParts(model)
    for _, part in ipairs(parts) do
        if not OriginalDroneParts[part] then
            OriginalDroneParts[part] = {
                Size = part.Size,
                Transparency = part.Transparency,
                CanCollide = part.CanCollide
            }
        end

        local base = OriginalDroneParts[part].Size
        local wantedSize = base * multiplier

        if part.Size ~= wantedSize then
            pcall(function() part.Size = wantedSize end)
        end
        if part.Transparency ~= Settings.DroneHitboxTransparency then
            pcall(function() part.Transparency = Settings.DroneHitboxTransparency end)
        end
        pcall(function()
            part.CanCollide = false
        end)
        pcall(function()
            part.Massless = true
        end)
    end
end

local function resetDronePart(part)
    local original = OriginalDroneParts[part]
    if not original then return end
    if part and part.Parent then
        pcall(function()
            part.Size = original.Size
            part.Transparency = original.Transparency
            part.CanCollide = original.CanCollide
        end)
    end
    OriginalDroneParts[part] = nil
end

local function resetDroneModelHitbox(model)
    if not model then return end
    for part, _ in pairs(OriginalDroneParts) do
        if part and part.Parent and part:IsDescendantOf(model) then
            resetDronePart(part)
        elseif not part or not part.Parent then
            OriginalDroneParts[part] = nil
        end
    end
end

local function resetAllDroneHitboxes()
    for part, _ in pairs(OriginalDroneParts) do
        resetDronePart(part)
    end
end

local function cleanupDroneHitboxes()
    for part, _ in pairs(OriginalDroneParts) do
        if not part or not part.Parent then
            OriginalDroneParts[part] = nil
        else
            local model = part:FindFirstAncestorOfClass("Model")
            if not model or not DroneModels[model] or not Settings.DroneHitboxExpander then
                resetDronePart(part)
            end
        end
    end
end

-- Main render loop
local lastWorldRefresh = 0

RunService.RenderStepped:Connect(function()
    Camera = Workspace.CurrentCamera or Camera

    local now = os.clock()
    if now - lastWorldRefresh >= 2 then
        lastWorldRefresh = now
        local ok = pcall(refreshWorldObjects)
        if ok then
            pcall(syncModelESPObjects, VehicleModels, VehicleESPObjects, Color3.fromRGB(255, 170, 50))
            pcall(syncModelESPObjects, DroneModels, DroneESPObjects, Color3.fromRGB(80, 200, 255))
            pcall(syncMissileESPObjects)
            pcall(cleanupDroneHitboxes)
        end
    end

    -- Silent aim cache (once per frame)
    refreshTargetCache()

    -- FOV
    if FOVCircle then
        FOVCircle.Visible = Settings.SilentAim and Settings.ShowFOV
        FOVCircle.Radius = Settings.FOV
        FOVCircle.Position = UserInputService:GetMouseLocation()
    end

    -- Player ESP
    local localChar = LocalPlayer.Character
    local localRoot = localChar and localChar:FindFirstChild("HumanoidRootPart")

    for plr, objects in pairs(ESPObjects) do
        if not Settings.ESP or not plr.Parent or not isEnemy(plr) or not isAlive(plr) then
            hideESP(objects)
            continue
        end

        local char = plr.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        local head = char and char:FindFirstChild("Head")

        if not hrp or not hum or not head then
            hideESP(objects)
            continue
        end

        local rootPos, onScreen = worldToScreen(hrp.Position)
        if not onScreen then
            hideESP(objects)
            continue
        end

        local headPos = worldToScreen(head.Position + Vector3.new(0, 0.5, 0))
        local legPos = worldToScreen(hrp.Position - Vector3.new(0, 3, 0))
        local height = math.abs(legPos.Y - headPos.Y)
        local width = height * 0.55

        local boxPos = Vector2.new(rootPos.X - width / 2, headPos.Y)
        local boxSize = Vector2.new(width, height)

        if objects.Box then
            objects.Box.Visible = Settings.ESPBoxes
            objects.Box.Position = boxPos
            objects.Box.Size = boxSize
        end

        if objects.Name then
            objects.Name.Visible = Settings.ESPNames
            objects.Name.Text = plr.DisplayName or plr.Name
            objects.Name.Position = Vector2.new(rootPos.X, headPos.Y - 16)
        end

        if objects.Health then
            local hp = math.floor(hum.Health)
            local maxHp = math.floor(hum.MaxHealth)
            objects.Health.Visible = Settings.ESPHealth
            objects.Health.Text = "HP: " .. hp .. "/" .. maxHp
            objects.Health.Position = Vector2.new(boxPos.X + boxSize.X + 2, boxPos.Y)
            local healthRatio = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
            objects.Health.Color = Color3.fromHSV(healthRatio * 0.33, 1, 1)
        end

        if objects.Distance then
            local dist = 0
            if localRoot then
                dist = math.floor((localRoot.Position - hrp.Position).Magnitude)
            end
            objects.Distance.Visible = Settings.ESPDistance
            objects.Distance.Text = tostring(dist) .. " studs"
            objects.Distance.Position = Vector2.new(rootPos.X, legPos.Y + 2)
        end
    end

    -- Vehicle ESP + prediction
    for model, objects in pairs(VehicleESPObjects) do
        renderModelESP(model, objects, Settings.VehicleESP, Settings.VehiclePrediction, "VEHICLE", Color3.fromRGB(255, 170, 50))
    end

    -- Drone ESP + prediction (drone models, e.g. "D-2 Bomber drone")
    for model, objects in pairs(DroneESPObjects) do
        renderModelESP(model, objects, Settings.DroneESP, Settings.VehiclePrediction, "DRONE", Color3.fromRGB(80, 200, 255))
    end

    -- Missile ESP + prediction
    for part, objects in pairs(MissileESPObjects) do
        renderMissileESP(part, objects)
    end
end)

-- Hitbox loops
RunService.Stepped:Connect(function()
    if Settings.HitboxExpander then
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character then
                if isEnemy(plr) and isAlive(plr) then
                    pcall(applyHitbox, plr.Character, Settings.HitboxSize)
                else
                    pcall(resetHitbox, plr.Character)
                end
            end
        end
    end

    if Settings.DroneHitboxExpander then
        for model, _ in pairs(DroneModels) do
            if model and model.Parent and not isLocalPlayersModel(model) then
                pcall(applyDroneHitbox, model, Settings.DroneHitboxSize)
            else
                pcall(resetDroneModelHitbox, model)
            end
        end
    else
        -- keep things clean if toggle got turned off between refreshes
        if next(OriginalDroneParts) ~= nil then
            pcall(resetAllDroneHitboxes)
        end
    end
end)

-- Silent Aim hook (namecall only; no global __index hook = no lag bomb)
local hookOk = false
pcall(function()
    if not hookmetamethod or not getnamecallmethod then
        warn("[Vesper] hookmetamethod/getnamecallmethod not available. Silent aim hook disabled.")
        return
    end

    local oldNamecall
    oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
        local method = getnamecallmethod()

        -- Cheap checks first (prevents lag)
        if not Settings.SilentAim or checkcaller() then
            return oldNamecall(self, ...)
        end

        local isRaycast = method == "Raycast"
        local isRay = (method == "FindPartOnRayWithIgnoreList"
            or method == "FindPartOnRayWithWhitelist"
            or method == "FindPartOnRay"
            or method == "findPartOnRay")

        if not (isRaycast or isRay) then
            return oldNamecall(self, ...)
        end

        local aimPart = CachedTargetPart
        if not aimPart or not aimPart.Parent then
            return oldNamecall(self, ...)
        end

        local args = { ... }
        local n = select("#", ...)

        if isRaycast and typeof(args[1]) == "Vector3" and typeof(args[2]) == "Vector3" then
            local origin = args[1]
            local direction = args[2]
            local distance = direction.Magnitude
            if distance <= 0 then distance = 1000 end
            args[2] = (aimPart.Position - origin).Unit * distance
            return oldNamecall(self, unpack(args, 1, n))
        elseif isRay and typeof(args[1]) == "Ray" then
            local ray = args[1]
            local origin = ray.Origin
            local distance = ray.Direction.Magnitude
            if distance <= 0 then distance = 1000 end
            args[1] = Ray.new(origin, (aimPart.Position - origin).Unit * distance)
            return oldNamecall(self, unpack(args, 1, n))
        end

        return oldNamecall(self, ...)
    end))

    hookOk = true
end)

-- UI (Rayfield)
local Rayfield = loadstring(game:HttpGet("https://sirius.menu/rayfield"))()

local Window = Rayfield:CreateWindow({
    Name = "Vesper Hub",
    LoadingTitle = "Vesper Hub",
    LoadingSubtitle = "silent aim + hitbox + esp + prediction",
    ConfigurationSaving = {
        Enabled = false
    },
    KeySystem = false
})

local MainTab = Window:CreateTab("Main", 4483362458)
local VisualsTab = Window:CreateTab("Visuals", 4483362458)
local MiscTab = Window:CreateTab("Misc", 4483362458)

MainTab:CreateSection("Silent Aim")

MainTab:CreateToggle({
    Name = "Silent Aim",
    CurrentValue = Settings.SilentAim,
    Flag = "SilentAim",
    Callback = function(Value)
        Settings.SilentAim = Value
        if not Value then
            CachedTarget = nil
            CachedTargetPart = nil
        end
    end
})

MainTab:CreateToggle({
    Name = "Team Check",
    CurrentValue = Settings.TeamCheck,
    Flag = "TeamCheck",
    Callback = function(Value)
        Settings.TeamCheck = Value
    end
})

MainTab:CreateDropdown({
    Name = "Aim Part",
    Options = {"Head", "HumanoidRootPart", "UpperTorso", "LowerTorso"},
    CurrentOption = {"Head"},
    MultipleOptions = false,
    Flag = "AimPart",
    Callback = function(Option)
        Settings.AimPart = type(Option) == "table" and Option[1] or Option
    end
})

MainTab:CreateSlider({
    Name = "FOV Radius",
    Range = {50, 500},
    Increment = 10,
    Suffix = "px",
    CurrentValue = Settings.FOV,
    Flag = "FOV",
    Callback = function(Value)
        Settings.FOV = Value
    end
})

MainTab:CreateToggle({
    Name = "Show FOV Circle",
    CurrentValue = Settings.ShowFOV,
    Flag = "ShowFOV",
    Callback = function(Value)
        Settings.ShowFOV = Value
    end
})

MainTab:CreateParagraph({
    Title = "Status",
    Content = hookOk
        and "Silent aim hook: ACTIVE (namecall hooked, cached target, no __index lag)."
        or "Silent aim hook: NOT ACTIVE (executor missing hookmetamethod/getnamecallmethod)."
})

VisualsTab:CreateSection("Player ESP")

VisualsTab:CreateToggle({
    Name = "Enable Player ESP",
    CurrentValue = Settings.ESP,
    Flag = "ESP",
    Callback = function(Value)
        Settings.ESP = Value
        if not Value then
            for _, objects in pairs(ESPObjects) do
                hideESP(objects)
            end
        end
    end
})

VisualsTab:CreateToggle({
    Name = "Boxes",
    CurrentValue = Settings.ESPBoxes,
    Flag = "ESPBoxes",
    Callback = function(Value)
        Settings.ESPBoxes = Value
    end
})

VisualsTab:CreateToggle({
    Name = "Names",
    CurrentValue = Settings.ESPNames,
    Flag = "ESPNames",
    Callback = function(Value)
        Settings.ESPNames = Value
    end
})

VisualsTab:CreateToggle({
    Name = "Health",
    CurrentValue = Settings.ESPHealth,
    Flag = "ESPHealth",
    Callback = function(Value)
        Settings.ESPHealth = Value
    end
})

VisualsTab:CreateToggle({
    Name = "Distance",
    CurrentValue = Settings.ESPDistance,
    Flag = "ESPDistance",
    Callback = function(Value)
        Settings.ESPDistance = Value
    end
})

VisualsTab:CreateSection("World ESP (Vehicles / Drones / Missiles)")

VisualsTab:CreateToggle({
    Name = "Vehicles ESP",
    CurrentValue = Settings.VehicleESP,
    Flag = "VehicleESP",
    Callback = function(Value)
        Settings.VehicleESP = Value
        if not Value and not Settings.VehiclePrediction then
            for _, objects in pairs(VehicleESPObjects) do
                hideESP(objects)
            end
        end
    end
})

VisualsTab:CreateToggle({
    Name = "Drones ESP (drone models like D-2 Bomber drone)",
    CurrentValue = Settings.DroneESP,
    Flag = "DroneESP",
    Callback = function(Value)
        Settings.DroneESP = Value
        if not Value and not Settings.VehiclePrediction then
            for _, objects in pairs(DroneESPObjects) do
                hideESP(objects)
            end
        end
    end
})

VisualsTab:CreateToggle({
    Name = "Missiles ESP",
    CurrentValue = Settings.MissileESP,
    Flag = "MissileESP",
    Callback = function(Value)
        Settings.MissileESP = Value
        if not Value and not Settings.MissilePrediction then
            for _, objects in pairs(MissileESPObjects) do
                hideESP(objects)
            end
        end
    end
})

VisualsTab:CreateToggle({
    Name = "Vehicle/Drone Path Prediction (where they're going)",
    CurrentValue = Settings.VehiclePrediction,
    Flag = "VehiclePrediction",
    Callback = function(Value)
        Settings.VehiclePrediction = Value
    end
})

VisualsTab:CreateToggle({
    Name = "Missile Prediction (path/impact direction)",
    CurrentValue = Settings.MissilePrediction,
    Flag = "MissilePrediction",
    Callback = function(Value)
        Settings.MissilePrediction = Value
    end
})

VisualsTab:CreateSlider({
    Name = "Prediction Time",
    Range = {0.5, 10},
    Increment = 0.5,
    Suffix = "s",
    CurrentValue = Settings.PredictionTime,
    Flag = "PredictionTime",
    Callback = function(Value)
        Settings.PredictionTime = Value
    end
})

VisualsTab:CreateSection("Hitbox Expander")

VisualsTab:CreateToggle({
    Name = "Player Hitbox Expander",
    CurrentValue = Settings.HitboxExpander,
    Flag = "HitboxExpander",
    Callback = function(Value)
        Settings.HitboxExpander = Value
        if not Value then
            resetAllHitboxes()
        end
    end
})

VisualsTab:CreateSlider({
    Name = "Player Hitbox Size Multiplier",
    Range = {1, 10},
    Increment = 0.5,
    Suffix = "x",
    CurrentValue = Settings.HitboxSize,
    Flag = "HitboxSize",
    Callback = function(Value)
        Settings.HitboxSize = Value
    end
})

VisualsTab:CreateSlider({
    Name = "Player Hitbox Transparency",
    Range = {0, 1},
    Increment = 0.05,
    Suffix = "",
    CurrentValue = Settings.HitboxTransparency,
    Flag = "HitboxTransparency",
    Callback = function(Value)
        Settings.HitboxTransparency = Value
    end
})

VisualsTab:CreateToggle({
    Name = "Drone Hitbox Expander (in-game drone hitboxes)",
    CurrentValue = Settings.DroneHitboxExpander,
    Flag = "DroneHitboxExpander",
    Callback = function(Value)
        Settings.DroneHitboxExpander = Value
        if not Value then
            resetAllDroneHitboxes()
        end
    end
})

VisualsTab:CreateSlider({
    Name = "Drone Hitbox Size Multiplier",
    Range = {1, 10},
    Increment = 0.5,
    Suffix = "x",
    CurrentValue = Settings.DroneHitboxSize,
    Flag = "DroneHitboxSize",
    Callback = function(Value)
        Settings.DroneHitboxSize = Value
    end
})

VisualsTab:CreateSlider({
    Name = "Drone Hitbox Transparency",
    Range = {0, 1},
    Increment = 0.05,
    Suffix = "",
    CurrentValue = Settings.DroneHitboxTransparency,
    Flag = "DroneHitboxTransparency",
    Callback = function(Value)
        Settings.DroneHitboxTransparency = Value
    end
})

MiscTab:CreateSection("Links")

MiscTab:CreateButton({
    Name = "Discord Invite (click to copy)",
    Callback = function()
        local invite = "https://discord.gg/R6m9P4vbax"
        local copied = false
        pcall(function()
            if setclipboard then
                setclipboard(invite)
                copied = true
            elseif toclipboard then
                toclipboard(invite)
                copied = true
            elseif syn and syn.write_clipboard then
                syn.write_clipboard(invite)
                copied = true
            end
        end)

        Rayfield:Notify({
            Title = "Discord",
            Content = copied and ("Copied: " .. invite) or ("Invite: " .. invite),
            Duration = 6
        })
    end,
})

MiscTab:CreateParagraph({
    Title = "Discord",
    Content = "https://discord.gg/R6m9P4vbax"
})

Rayfield:Notify({
    Title = "Vesper Hub Loaded",
    Content = "Drone ESP catches models named like 'D-2 Bomber drone'. Discord invite is in Misc.",
    Duration = 6
})

print("[Vesper Hub] Loaded. Silent aim hook:", hookOk and "ACTIVE" or "NOT ACTIVE")
