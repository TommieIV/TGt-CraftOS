
-- TGt CraftOS
-- TREE-001 Controller v0.1

local saw = peripheral.wrap("electric_motor_0")
local planter = peripheral.wrap("electric_motor_1")
local bonemeal = peripheral.wrap("electric_motor_2")

local sensor = "back"
local configFile = "tree.cfg"

local cfg = {
    extendRPM = 32,
    extendTime = 3,
    retractRPM = -32,
    retractTime = 3,
    plantRPM = 32,
    plantTime = 2,
    boneRPM = 64,
    boneTimeout = 30,
    cycleDelay = 1,
    cycles = 0
}

local status = "Standby"
local mode = "IDLE"
local running = false
local fault = nil

-- CONFIGURATION

local function saveConfig()
    local f = fs.open(configFile, "w")
    f.write(textutils.serialize(cfg))
    f.close()
end

local function loadConfig()
    if fs.exists(configFile) then
        local f = fs.open(configFile, "r")
        local data = textutils.unserialize(f.readAll())
        f.close()

        if type(data) == "table" then
            for k, v in pairs(cfg) do
                if type(data[k]) == "number" then
                    cfg[k] = data[k]
                end
            end
        end
    end
end

-- MOTOR CONTROL

local function stopAll()
    for _, motor in pairs({
        saw = saw,
        planter = planter,
        bonemeal = bonemeal
    }) do
        pcall(function()
            motor.stop()
        end)
    end
end

stopAll()

if not saw or not planter or not bonemeal then
    error("One or more motors are missing!")
end

loadConfig()

local function treeDetected()
    return redstone.getInput(sensor)
end

-- DISPLAY

local function header(page)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1, 1)

    term.setTextColor(colors.red)
    print("TGt CraftOS")
    term.setTextColor(colors.white)
    print("TREE-001 | " .. page)
    term.setTextColor(colors.gray)
    print(string.rep("-", term.getSize()))
    term.setTextColor(colors.white)
end

local function indicator(label, active)
    term.setTextColor(colors.white)
    write(label .. ": ")

    if active then
        term.setTextColor(colors.lime)
        print("ACTIVE")
    else
        term.setTextColor(colors.gray)
        print("OFF")
    end

    term.setTextColor(colors.white)
end

local function motorActive(motor)
    local ok, speed = pcall(motor.getSpeed)
    return ok and speed ~= 0
end

local function dashboard()
    header("LIVE CONTROL")

    write("Mode: ")
    term.setTextColor(colors.cyan)
    print(mode)

    term.setTextColor(colors.white)
    print("Status: " .. status)
    print("Harvest cycles: " .. cfg.cycles)
    print("")

    indicator("Tree sensor", treeDetected())
    indicator("Saw", motorActive(saw))
    indicator("Planter", motorActive(planter))
    indicator("Bone meal", motorActive(bonemeal))

    if fault then
        print("")
        term.setTextColor(colors.red)
        print("FAULT: " .. fault)
    end

    term.setTextColor(colors.yellow)
    print("")
    print("[X] Stop all motors")
    term.setTextColor(colors.white)
end

-- TIMED OPERATIONS

local function waitSeconds(seconds)
    local finish = os.epoch("utc") + seconds * 1000

    while running and os.epoch("utc") < finish do
        sleep(0.1)
    end
end

local function runMotor(motor, rpm, seconds, message)
    if not running then return end

    status = message
    motor.setSpeed(rpm)

    waitSeconds(seconds)

    motor.stop()
end

local function setFault(message)
    fault = message
    status = "Fault - stopped"
    running = false
    stopAll()
end

-- AUTOMATIC HARVESTING

local function automatic()

    -- Establish saw home position
    runMotor(
        saw,
        cfg.retractRPM,
        cfg.retractTime,
        "Homing saw"
    )

    while running do

        -- Skip planting if a tree exists
        if not treeDetected() then

            runMotor(
                planter,
                cfg.plantRPM,
                cfg.plantTime,
                "Planting sapling"
            )

            if not running then break end

            -- Apply bone meal until tree grows
            if not treeDetected() then
                status = "Growing tree"
                bonemeal.setSpeed(cfg.boneRPM)

                local started = os.epoch("utc")

                while running and not treeDetected() do

                    local elapsed =
                        (os.epoch("utc") - started) / 1000

                    if elapsed >= cfg.boneTimeout then
                        setFault("Tree growth timeout")
                        return
                    end

                    sleep(0.1)
                end

                bonemeal.stop()
            end
        end

        if not running then break end

        -- Harvest tree
        runMotor(
            saw,
            cfg.extendRPM,
            cfg.extendTime,
            "Harvesting tree"
        )

        if not running then break end

        -- Retract saw
        runMotor(
            saw,
            cfg.retractRPM,
            cfg.retractTime,
            "Retracting saw"
        )

        if not running then break end

        -- Verify tree is gone
        waitSeconds(0.5)

        if not running then break end

        if treeDetected() then
            setFault("Tree still detected after harvest")
            return
        end

        -- Record completed cycle
        cfg.cycles = cfg.cycles + 1
        saveConfig()

        status = "Cycle complete"
        waitSeconds(cfg.cycleDelay)
    end
end

-- LIVE OPERATION AND EMERGENCY STOP

local function runOperation(operation, selectedMode)
    stopAll()

    fault = nil
    mode = selectedMode
    running = true

    local function worker()
        operation()
        running = false
    end

    local function display()
        while running do
            dashboard()
            sleep(0.2)
        end
    end

    local function controls()
        while running do
            local _, key = os.pullEvent("key")

            if key == keys.x then
                running = false
                status = "Operator stopped"
                stopAll()
                return
            end
        end
    end

    local ok, err = pcall(function()
        parallel.waitForAny(worker, display, controls)
    end)

    running = false
    stopAll()

    if not ok then
        fault = tostring(err)
    end

    mode = "IDLE"

    if fault then
        status = "Fault - stopped"
    elseif status ~= "Operator stopped" then
        status = "Operation complete"
    end

    dashboard()
    print("")
    print("Press any key to return")
    os.pullEvent("key")
end

-- CALIBRATION MENU

local fields = {
    {"Saw extend RPM", "extendRPM"},
    {"Saw extend seconds", "extendTime"},
    {"Saw retract RPM", "retractRPM"},
    {"Saw retract seconds", "retractTime"},
    {"Planter RPM", "plantRPM"},
    {"Planter seconds", "plantTime"},
    {"Bone meal RPM", "boneRPM"},
    {"Growth timeout seconds", "boneTimeout"},
    {"Cycle delay seconds", "cycleDelay"}
}

local function calibration()
    while true do
        header("CALIBRATION")

        for i, field in ipairs(fields) do
            print(i .. ". " .. field[1] ..
                ": " .. cfg[field[2]])
        end

        print("")
        print("0. Save and return")
        write("Select: ")

        local choice = tonumber(read())

        if choice == 0 then
            saveConfig()
            return
        end

        local field = fields[choice]

        if field then
            print("")
            print(field[1])
            write("New value: ")

            local value = tonumber(read())
            local key = field[2]

            if value then
                local valid = false

                if key:find("RPM") then
                    valid = value ~= 0
                        and math.abs(value) <= 256
                        and value == math.floor(value)
                else
                    valid = value > 0 and value <= 3600
                end

                if valid then
                    cfg[key] = value
                    saveConfig()
                else
                    print("Invalid value")
                    sleep(1)
                end
            end
        end
    end
end

-- MANUAL CONTROL MENU

local function manual()
    while true do
        header("MANUAL CONTROL")

        print("1. Extend saw")
        print("2. Retract saw")
        print("3. Test planter")
        print("4. Test bone meal")
        print("5. Stop all motors")
        print("0. Return")
        print("")
        write("Select: ")

        local choice = read()

        if choice == "1" then
            runOperation(function()
                runMotor(
                    saw,
                    cfg.extendRPM,
                    cfg.extendTime,
                    "Extending saw"
                )
            end, "MANUAL")

        elseif choice == "2" then
            runOperation(function()
                runMotor(
                    saw,
                    cfg.retractRPM,
                    cfg.retractTime,
                    "Retracting saw"
                )
            end, "MANUAL")

        elseif choice == "3" then
            runOperation(function()
                runMotor(
                    planter,
                    cfg.plantRPM,
                    cfg.plantTime,
                    "Testing planter"
                )
            end, "MANUAL")

        elseif choice == "4" then
            runOperation(function()
                runMotor(
                    bonemeal,
                    cfg.boneRPM,
                    2,
                    "Testing bone meal"
                )
            end, "MANUAL")

        elseif choice == "5" then
            stopAll()
            print("All motors stopped")
            sleep(1)

        elseif choice == "0" then
            return
        end
    end
end

-- MAIN MENU

local function main()
    while true do
        header("MAIN MENU")

        term.setTextColor(colors.lime)
        print("SYSTEM ONLINE")
        term.setTextColor(colors.white)

        print("Harvest cycles: " .. cfg.cycles)
        indicator("Tree sensor", treeDetected())

        print("")
        print("1. Start automatic operation")
        print("2. Manual controls")
        print("3. Calibration & settings")
        print("4. Stop all motors")
        print("5. Reset production counter")
        print("0. Exit controller")
        print("")
        write("Select: ")

        local choice = read()

        if choice == "1" then
            runOperation(automatic, "AUTOMATIC")

        elseif choice == "2" then
            manual()

        elseif choice == "3" then
            calibration()

        elseif choice == "4" then
            stopAll()
            print("All motors stopped")
            sleep(1)

        elseif choice == "5" then
            write("Reset counter? (y/n): ")

            if read():lower() == "y" then
                cfg.cycles = 0
                saveConfig()
            end

        elseif choice == "0" then
            return
        end
    end
end

-- SAFE PROGRAM EXECUTION

local ok, err = pcall(main)

running = false
stopAll()

term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)

print("TREE-001 stopped.")

if not ok then
    print(tostring(err))
end
