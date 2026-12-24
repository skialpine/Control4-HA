-- One instance per physical button and subscription. Times are monotonic milliseconds.
-- Advance on the returned deadline even if no more edges arrive.
local Button = {}
Button.__index = Button

function Button.new(window, hold, emit, includeEdges)
  assert((window == "native" or window > 0) and hold > 0)
  return setmetatable({ window = window, hold = hold, emit = emit, includeEdges = includeEdges, count = 0 }, Button)
end

-- Supply live source classifications only. Raw mode owns its own counts.
function Button:classified(count)
  if self.window == "native" and (count == 1 or count == 2 or count == 3) then
    self.emit("press", count)
  end
end

function Button:reset()
  self.count, self.down, self.held, self.due = 0, false, false, nil
end

function Button:advance(now)
  if self.due and now >= self.due then
    self.due = nil
    if self.down then
      self.held = true
      self.emit("hold_start")
    else
      local count = self.count
      self.count = 0
      self.emit("press", count)
    end
  end
  return self.due
end

function Button:edge(now, pressed)
  self:advance(now)
  -- A wireless keypad can lose a release. Finish that hold so this press counts.
  -- Sooner than a hold, it is more likely the same press delivered twice.
  if pressed and self.held then
    self:edge(now, false)
  end
  if pressed and not self.down then
    self.down = true
    self.due = now + self.hold
    if self.includeEdges then
      self.emit("down")
    end
  elseif not pressed and self.down then
    self.down = false
    if self.includeEdges then
      self.emit("up")
    end
    if self.held then
      self:reset()
      self.emit("release")
    elseif self.window == "native" then
      self.due = nil
    else
      self.count = self.count + 1
      if self.count == 3 then
        self:reset()
        self.emit("press", 3)
      else
        self.due = now + self.window
      end
    end
  end
  return self.due
end

return Button
