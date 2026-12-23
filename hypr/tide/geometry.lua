-- Window geometry for the tide layouts (SPEC.md §6), kept free of any
-- Hyprland API so it can be tested with plain Lua.
--
-- Every function takes the work area as a box {x, y, w, h} and returns one
-- box per tiled window, in window order: masters first, then the stack.
-- Boxes are on whole pixels and neighbors share an edge, so the tiles cover
-- the area exactly with no gaps and no overlap.

local M = {}

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end
M.clamp = clamp

-- Cut [start, start + len) into pieces weighted by `weights`, on integer
-- edges. Rounding each edge rather than each size keeps the pieces
-- contiguous and their total exactly `len`.
local function spans(start, len, weights)
    local total = 0
    for _, wt in ipairs(weights) do
        total = total + wt
    end
    local out = {}
    local acc = 0
    local prev = math.floor(start + 0.5)
    for i, wt in ipairs(weights) do
        acc = acc + wt
        local edge = math.floor(start + len * acc / total + 0.5)
        out[i] = { pos = prev, size = edge - prev }
        prev = edge
    end
    return out
end

local function equal(n)
    local w = {}
    for i = 1, n do
        w[i] = 1
    end
    return w
end

-- Boxes for columns across `area`, weighted by `weights`.
function M.columns(area, weights)
    local boxes = {}
    local ys = spans(area.y, area.h, { 1 })[1]
    for i, s in ipairs(spans(area.x, area.w, weights)) do
        boxes[i] = { x = s.pos, y = ys.pos, w = s.size, h = ys.size }
    end
    return boxes
end

-- `n` equal rows down `area`.
function M.rows(area, n)
    local boxes = {}
    local xs = spans(area.x, area.w, { 1 })[1]
    for i, s in ipairs(spans(area.y, area.h, equal(n))) do
        boxes[i] = { x = xs.pos, y = s.pos, w = xs.size, h = s.size }
    end
    return boxes
end

local function append(dst, src)
    for _, b in ipairs(src) do
        dst[#dst + 1] = b
    end
    return dst
end

-- The width fraction for a lone window. `rules` is a list of
-- {min_aspect = a, width = f}; the rule with the largest min_aspect that the
-- area's aspect ratio reaches wins, and nothing matching means full width.
function M.single_width(area, rules)
    local aspect = area.h > 0 and area.w / area.h or 0
    local best, width = -1, 1.0
    for _, r in ipairs(rules or {}) do
        if aspect >= r.min_aspect and r.min_aspect > best then
            best, width = r.min_aspect, r.width
        end
    end
    return clamp(width, 0.1, 1.0)
end

-- A lone window, centered at `single_width` of the area.
function M.single(area, rules)
    local f = M.single_width(area, rules)
    if f >= 1.0 then
        return M.columns(area, { 1 })
    end
    local side = (1 - f) / 2
    return { M.columns(area, { side, f, side })[2] }
end

-- Master column on the left, stack on the right (dwm "tile").
function M.tile(area, n, o)
    if n <= 0 then
        return {}
    end
    local m = clamp(o.nmaster or 1, 0, n)
    if m == 0 or m == n then
        return M.rows(area, n)
    end
    local cols = M.columns(area, { o.mfact, 1 - o.mfact })
    return append(M.rows(cols[1], m), M.rows(cols[2], n - m))
end

-- Column weights for multi-column layouts (threecol with 2+ stack windows,
-- twocol with 2+ columns), summing to 1. Returns nil for single-column or
-- plain 2-column mfact layouts.
function M.col_weights(mode, n, o)
    if n < 2 or o == nil then
        return nil
    end
    if mode == "threecol" then
        local m = clamp(o.nmaster or 1, 1, n)
        if n - m < 2 then
            return nil
        end
        if type(o.col_w) == "table" and #o.col_w == 3 then
            return { o.col_w[1], o.col_w[2], o.col_w[3] }
        end
        if o.mfact == nil then
            return nil
        end
        local side = (1 - o.mfact) / 2
        return { side, o.mfact, side }
    elseif mode == "twocol" then
        local m = clamp(o.nmaster or 2, 1, n)
        local k = m == n and m or m + 1
        if k < 2 then
            return nil
        end
        if type(o.col_w) == "table" and #o.col_w == k then
            local w = {}
            for i = 1, k do
                w[i] = o.col_w[i]
            end
            return w
        end
        local w = {}
        if m == n then
            for i = 1, m do
                w[i] = 1 / m
            end
        else
            if o.mfact == nil then
                return nil
            end
            for i = 1, m do
                w[i] = o.mfact / m
            end
            w[m + 1] = 1 - o.mfact
        end
        return w
    end
    return nil
end

-- Master centered with a stack either side. With a single stack window
-- there is nothing to balance, so it is master + one column. Stack windows
-- alternate right, left, right... so adding one never moves the others to
-- the other side.
function M.threecol(area, n, o)
    if n <= 0 then
        return {}
    end
    local m = clamp(o.nmaster or 1, 1, n)
    local s = n - m
    if s == 0 then
        return M.rows(area, n)
    end
    if s == 1 then
        local cols = M.columns(area, { o.mfact, 1 - o.mfact })
        return append(M.rows(cols[1], m), { cols[2] })
    end
    local cols = M.columns(area, M.col_weights("threecol", n, o))
    local nright = math.ceil(s / 2)
    local right = M.rows(cols[3], nright)
    local left = M.rows(cols[1], s - nright)
    local boxes = M.rows(cols[2], m)
    local r, l = 0, 0
    for k = 1, s do
        if k % 2 == 1 then
            r = r + 1
            boxes[#boxes + 1] = right[r]
        else
            l = l + 1
            boxes[#boxes + 1] = left[l]
        end
    end
    return boxes
end

-- Masters as full-height columns side by side, the rest stacked on the
-- right. With no stack the masters share the whole width.
function M.twocol(area, n, o)
    if n <= 0 then
        return {}
    end
    local m = clamp(o.nmaster or 2, 1, n)
    local w = M.col_weights("twocol", n, o) or { 1 }
    local cols = M.columns(area, w)
    local boxes = {}
    for i = 1, m do
        boxes[i] = cols[i]
    end
    if m < n then
        return append(boxes, M.rows(cols[m + 1], n - m))
    end
    return boxes
end

-- Every window fills the area; the focused one is on top.
function M.monocle(area, n)
    local boxes = {}
    for i = 1, n do
        boxes[i] = M.columns(area, { 1 })[1]
    end
    return boxes
end

M.modes = { "tile", "threecol", "twocol", "monocle" }

-- mfact's range, which the layout's mfact layoutmsg clamps to as well.
M.mfact_min, M.mfact_max = 0.1, 0.9

-- The interior vertical edges a pointer can drag in `mode` with `n` windows:
-- lines down the whole area, each `{ x = ..., kind = ... }` with x the first
-- pixel right of the edge. Screen edges are never returned.
--   "left"   the master side spans from the area's left edge to x (tile,
--            threecol with one stack window), setting mfact;
--   "col"    boundary between column `col` and `col + 1` of `ncols` (twocol
--            with 2+ columns, threecol with stacks either side), moving only
--            that boundary via drag_cols.
-- Rows within a column are always equal, so they have no edge here. A lone
-- window and monocle have none either.
function M.split_edges(mode, area, n, o)
    if n < 2 or o == nil then
        return {}
    end
    if mode == "tile" then
        if o.mfact == nil then
            return {}
        end
        local m = clamp(o.nmaster or 1, 0, n)
        if m == 0 or m == n then
            return {}
        end
        return { { x = M.columns(area, { o.mfact, 1 - o.mfact })[2].x, kind = "left" } }
    elseif mode == "threecol" then
        local s = n - clamp(o.nmaster or 1, 1, n)
        if s == 0 then
            return {}
        elseif s == 1 then
            if o.mfact == nil then
                return {}
            end
            return { { x = M.columns(area, { o.mfact, 1 - o.mfact })[2].x, kind = "left" } }
        end
        local w = M.col_weights("threecol", n, o)
        if not w then
            return {}
        end
        local cols = M.columns(area, w)
        return {
            { x = cols[2].x, kind = "col", col = 1, ncols = 3 },
            { x = cols[3].x, kind = "col", col = 2, ncols = 3 },
        }
    elseif mode == "twocol" then
        local w = M.col_weights("twocol", n, o)
        if not w then
            return {}
        end
        local cols = M.columns(area, w)
        local edges = {}
        for i = 1, #w - 1 do
            edges[i] = { x = cols[i + 1].x, kind = "col", col = i, ncols = #w }
        end
        return edges
    end
    return {}
end

-- The edge of `edges` whose grab zone holds the point (x, y): `grab`
-- pixels either side of it, down the area's height. An edge's own
-- `grab_left` or `grab_right` reaches further that way, where a shadow
-- falls: between its `grab_top` and `grab_bottom`, or down the whole
-- height without them. When zones overlap, the nearest edge wins. nil if
-- none does.
function M.edge_at(edges, area, x, y, grab)
    if grab <= 0 or y < area.y or y >= area.y + area.h then
        return nil
    end
    local best, best_dist
    for _, e in ipairs(edges) do
        local left, right = grab, grab
        if y >= (e.grab_top or y) and y < (e.grab_bottom or y + 1) then
            left, right = math.max(grab, e.grab_left or 0), math.max(grab, e.grab_right or 0)
        end
        if x >= e.x - left and x < e.x + right then
            local d = math.abs(x - e.x)
            if not best or d < best_dist then
                best, best_dist = e, d
            end
        end
    end
    return best
end

-- The mfact that puts `edge` at x, clamped to mfact's range. A centered
-- master's side keeps its own direction: dragged past the center, it
-- holds the master at its narrowest rather than growing it again.
function M.drag_mfact(edge, area, x)
    if area.w <= 0 then
        return nil
    end
    local f
    if edge.kind == "center" then
        local from_center = x - (area.x + area.w / 2)
        if edge.side == "left" then
            from_center = -from_center
        end
        f = 2 * from_center / area.w
    else
        f = (x - area.x) / area.w
    end
    return clamp(f, M.mfact_min, M.mfact_max)
end

-- New column weights (and optional updated mfact) when dragging a "col" edge
-- to x, moving only the boundary between column edge.col and edge.col + 1.
function M.drag_cols(mode, n, o, edge, area, x)
    if area.w <= 0 or not edge or edge.kind ~= "col" then
        return nil
    end
    local w = M.col_weights(mode, n, o)
    local c = edge.col
    if not w or #w ~= edge.ncols or c < 1 or c >= #w then
        return nil
    end
    local prefix = 0
    for i = 1, c - 1 do
        prefix = prefix + w[i]
    end
    local pair = w[c] + w[c + 1]
    -- Valid mfact in [0.1, 0.9] can give columns as narrow as 0.1 / (k - 1);
    -- half that keeps every edge movable without jumping.
    local min_w = #w == 2 and 0.1 or (0.05 / (#w - 1))
    if min_w > pair / 2 then
        min_w = pair / 2
    end
    local v = (x - area.x) / area.w
    local left_w = clamp(v - prefix, min_w, pair - min_w)
    w[c] = left_w
    w[c + 1] = pair - left_w
    local mfact
    if mode == "threecol" then
        mfact = clamp(w[2], M.mfact_min, M.mfact_max)
    elseif mode == "twocol" then
        local m = clamp(o.nmaster or 2, 1, n)
        if m < n then
            local sum = 0
            for i = 1, m do
                sum = sum + w[i]
            end
            mfact = clamp(sum, M.mfact_min, M.mfact_max)
        end
    end
    return w, mfact
end

-- Whether the point (x, y) is inside `box`, or within `pad` pixels of it.
function M.contains(box, x, y, pad)
    pad = pad or 0
    return x >= box.x - pad and x < box.x + box.w + pad and y >= box.y - pad and y < box.y + box.h + pad
end

-- The smallest box holding every box of `boxes`, or nil if there are none.
-- The tiles of two or more windows cover the work area exactly, so theirs
-- is the area they were laid out in.
function M.bounds(boxes)
    local x0, y0, x1, y1
    for _, b in ipairs(boxes) do
        x0 = x0 and math.min(x0, b.x) or b.x
        y0 = y0 and math.min(y0, b.y) or b.y
        x1 = x1 and math.max(x1, b.x + b.w) or b.x + b.w
        y1 = y1 and math.max(y1, b.y + b.h) or b.y + b.h
    end
    if x0 then
        return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
    end
end

-- Boxes for `n` windows in `mode`. A lone window follows the single-window
-- rule in every mode.
function M.arrange(mode, area, n, o, single_rules)
    if n == 1 then
        return M.single(area, single_rules)
    end
    local f = M[mode]
    if type(f) ~= "function" then
        error("unknown layout mode: " .. tostring(mode))
    end
    return f(area, n, o or {})
end

return M
