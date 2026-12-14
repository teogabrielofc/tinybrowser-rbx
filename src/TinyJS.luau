-- TinyJS.luau: a compact JavaScript subset (lexer -> parser -> AST interpreter)
-- with a small DOM API so inline page scripts can mutate the TinyBrowser DOM.
-- It is intentionally defensive: errors and step limits are logged, never fatal.

local Renderer = require(script.Parent:WaitForChild("Renderer"))
local Media = require(script.Parent:WaitForChild("Media"))

local TinyJS = {}

local KEYWORDS = {}
for _, k in ipairs({ "var", "let", "const", "function", "return", "if", "else", "for", "while", "do", "break", "continue", "true", "false", "null", "undefined", "new", "typeof", "void", "this", "try", "catch", "finally", "throw", "delete", "in", "of", "instanceof", "switch", "case", "default" }) do KEYWORDS[k] = true end

-- Lexer ----------------------------------------------------------------------
local ESCAPES = { n = "\n", t = "\t", r = "\r", ["\\"] = "\\", ["'"] = "'", ['"'] = '"', ["`"] = "`", ["0"] = "\0" }

local function lex(src)
	local tokens = {}
	local i, n = 1, #src
	local function push(ttype, value, extra)
		local t = { type = ttype, value = value }
		if extra then for k, v in pairs(extra) do t[k] = v end end
		tokens[#tokens + 1] = t
	end
	while i <= n do
		local ch = src:sub(i, i)
		if ch:match("%s") then
			i += 1
		elseif ch == "/" and src:sub(i, i + 1) == "//" then
			local nl = src:find("\n", i + 1, true)
			i = nl and (nl + 1) or (n + 1)
		elseif ch == "/" and src:sub(i, i + 1) == "/*" then
			local e = src:find("*/", i + 2, true)
			i = e and (e + 2) or (n + 1)
		elseif ch:match("[%a_$]") then
			local j = i + 1
			while j <= n and src:sub(j, j):match("[%w_$]") do j += 1 end
			local word = src:sub(i, j - 1)
			push(KEYWORDS[word] and "keyword" or "ident", word)
			i = j
		elseif ch:match("%d") or (ch == "." and src:sub(i + 1, i + 1):match("%d")) then
			local j = i + 1
			while j <= n and src:sub(j, j):match("[%d%.]") do j += 1 end
			if src:sub(j, j):lower() == "e" then
				j += 1
				if src:sub(j, j) == "+" or src:sub(j, j) == "-" then j += 1 end
				while j <= n and src:sub(j, j):match("%d") do j += 1 end
			end
			push("num", tonumber(src:sub(i, j - 1)) or 0)
			i = j
		elseif ch == "'" or ch == '"' then
			local quote = ch
			i += 1
			local buf = {}
			while i <= n do
				local c = src:sub(i, i)
				if c == quote then i += 1; break
				elseif c == "\\" then
					local nx = src:sub(i + 1, i + 1)
					if nx == "u" and src:sub(i + 2, i + 5):match("^%x%x%x%x$") then
						local code = tonumber(src:sub(i + 2, i + 5), 16)
						buf[#buf + 1] = code < 128 and string.char(code) or utf8.char(code)
						i += 6
					else
						buf[#buf + 1] = ESCAPES[nx] or nx
						i += 2
					end
				elseif c == "\n" then break
				else buf[#buf + 1] = c; i += 1 end
			end
			push("str", table.concat(buf))
		elseif ch == "`" then
			i += 1
			local parts, buf = {}, {}
			while i <= n do
				local c = src:sub(i, i)
				if c == "\\" then
					local nx = src:sub(i + 1, i + 1)
					buf[#buf + 1] = ESCAPES[nx] or nx
					i += 2
				elseif c == "`" then i += 1; break
				elseif c == "$" and src:sub(i + 1, i + 1) == "{" then
					parts[#parts + 1] = { text = table.concat(buf) }
					buf = {}
					i += 2
					local start = i
					local depth = 1
					while i <= n and depth > 0 do
						local cc = src:sub(i, i)
						if cc == "{" then depth += 1
						elseif cc == "}" then depth -= 1; if depth == 0 then break end end
						i += 1
					end
					parts[#parts + 1] = { expr = src:sub(start, i - 1) }
					i += 1
				else
					buf[#buf + 1] = c; i += 1
				end
			end
			parts[#parts + 1] = { text = table.concat(buf) }
			push("template", "", { parts = parts })
		else
			local three = src:sub(i, i + 2)
			local two = src:sub(i, i + 1)
			if three == "===" or three == "!==" then
				push("punct", three); i += 3
			elseif two == "==" or two == "!=" or two == "<=" or two == ">=" or two == "&&" or two == "||" or two == "=>" or two == "++" or two == "--" or two == "+=" or two == "-=" or two == "*=" or two == "/=" or two == "%=" or two == "**" then
				push("punct", two); i += 2
			else
				push("punct", ch); i += 1
			end
		end
	end
	push("eof", "")
	return tokens
end

-- Parser ---------------------------------------------------------------------
local Parser = {}
Parser.__index = Parser

local function newParser(src)
	return setmetatable({ tokens = lex(src), pos = 1 }, Parser)
end
function Parser:peek(off) return self.tokens[self.pos + (off or 0)] end
function Parser:next() local t = self.tokens[self.pos]; self.pos += 1; return t end
function Parser:is(v) local t = self:peek(); return t ~= nil and t.value == v end
function Parser:isType(ty) local t = self:peek(); return t ~= nil and t.type == ty end
function Parser:match(v) if self:is(v) then return self:next() end return nil end
function Parser:error(msg)
	local t = self:peek()
	error({ __parse = true, message = msg .. " (perto de '" .. tostring(t and t.value) .. "')" }, 0)
end
function Parser:eat(v)
	if self:is(v) then return self:next() end
	self:error("esperado '" .. tostring(v) .. "'")
end
function Parser:expectIdent()
	local t = self:next()
	if not t or t.type ~= "ident" then self:error("esperado identificador") end
	return t.value
end
function Parser:parseProgram()
	local body = {}
	while not self:isType("eof") do
		local s = self:parseStatement()
		if s then body[#body + 1] = s end
	end
	return { type = "Program", body = body }
end
function Parser:parseBlock()
	self:eat("{")
	local body = {}
	while not self:is("}") and not self:isType("eof") do
		local s = self:parseStatement()
		if s then body[#body + 1] = s end
	end
	self:eat("}")
	return { type = "Block", body = body }
end
function Parser:parseParams()
	self:eat("(")
	local params = {}
	while not self:is(")") and not self:isType("eof") do
		params[#params + 1] = self:expectIdent()
		if not self:match(",") then break end
	end
	self:eat(")")
	return params
end
function Parser:parseVarDecl(kind, consumeSemi)
	local decls = {}
	repeat
		local name = self:expectIdent()
		local init = nil
		if self:match("=") then init = self:parseAssignment() end
		decls[#decls + 1] = { name = name, init = init }
	until not self:match(",")
	if consumeSemi then self:match(";") end
	return { type = "VarDecl", kind = kind, decls = decls }
end
function Parser:parseStatement()
	local t = self:peek()
	if not t or t.type == "eof" then return nil end
	if t.value == ";" then self:next(); return { type = "Empty" } end
	if t.value == "{" then return self:parseBlock() end
	if t.value == "var" or t.value == "let" or t.value == "const" then
		self:next()
		return self:parseVarDecl(t.value, true)
	end
	if t.value == "function" then
		self:next()
		local name = self:expectIdent()
		local params = self:parseParams()
		local body = self:parseBlock()
		return { type = "FunctionDecl", name = name, params = params, body = body }
	end
	if t.value == "if" then
		self:next(); self:eat("(")
		local test = self:parseExpression()
		self:eat(")")
		local cons = self:parseStatement()
		local alt = nil
		if self:match("else") then alt = self:parseStatement() end
		return { type = "If", test = test, consequent = cons, alternate = alt }
	end
	if t.value == "while" then
		self:next(); self:eat("(")
		local test = self:parseExpression()
		self:eat(")")
		return { type = "While", test = test, body = self:parseStatement() }
	end
	if t.value == "do" then
		self:next()
		local body = self:parseStatement()
		self:eat("while"); self:eat("(")
		local test = self:parseExpression()
		self:eat(")"); self:match(";")
		return { type = "DoWhile", test = test, body = body }
	end
	if t.value == "for" then
		self:next(); self:eat("(")
		local init = nil
		if self:is(";") then self:next()
		else
			local it = self:peek()
			if it.value == "var" or it.value == "let" or it.value == "const" then
				self:next(); init = self:parseVarDecl(it.value, false)
			else
				init = { type = "ExprStmt", expression = self:parseExpression() }
			end
			self:eat(";")
		end
		local test = nil
		if not self:is(";") then test = self:parseExpression() end
		self:eat(";")
		local update = nil
		if not self:is(")") then update = self:parseExpression() end
		self:eat(")")
		local body = self:parseStatement()
		return { type = "For", init = init, test = test, update = update, body = body }
	end
	if t.value == "return" then
		self:next()
		local arg = nil
		if not self:is(";") and not self:is("}") and not self:isType("eof") then arg = self:parseExpression() end
		self:match(";")
		return { type = "Return", argument = arg }
	end
	if t.value == "break" then self:next(); self:match(";"); return { type = "Break" } end
	if t.value == "continue" then self:next(); self:match(";"); return { type = "Continue" } end
	if t.value == "throw" then self:next(); local arg = self:parseExpression(); self:match(";"); return { type = "Throw", argument = arg } end
	if t.value == "try" then
		self:next()
		local block = self:parseBlock()
		local handler = nil
		if self:match("catch") then
			local param = nil
			if self:match("(") then param = self:expectIdent(); self:eat(")") end
			handler = { param = param, body = self:parseBlock() }
		end
		local finalizer = nil
		if self:match("finally") then finalizer = self:parseBlock() end
		return { type = "Try", block = block, handler = handler, finalizer = finalizer }
	end
	local expr = self:parseExpression()
	self:match(";")
	return { type = "ExprStmt", expression = expr }
end

local BIN_PREC = { ["||"] = 1, ["&&"] = 2, ["=="] = 3, ["!="] = 3, ["==="] = 3, ["!=="] = 3, ["<"] = 4, [">"] = 4, ["<="] = 4, [">="] = 4, ["+"] = 5, ["-"] = 5, ["*"] = 6, ["/"] = 6, ["%"] = 6, ["**"] = 7 }
local ASSIGN_OPS = { ["="] = true, ["+="] = true, ["-="] = true, ["*="] = true, ["/="] = true, ["%="] = true }

function Parser:parseExpression() return self:parseAssignment() end

function Parser:tryArrow()
	local t = self:peek()
	if t.type == "ident" and self:peek(1) and self:peek(1).value == "=>" then
		self:next(); self:next()
		return self:parseArrowBody({ t.value })
	end
	if t.value == "(" then
		local depth, j = 0, self.pos
		while true do
			local tok = self.tokens[j]
			if not tok or tok.type == "eof" then return nil end
			if tok.value == "(" then depth += 1
			elseif tok.value == ")" then depth -= 1; if depth == 0 then break end end
			j += 1
		end
		local after = self.tokens[j + 1]
		if after and after.value == "=>" then
			self:next()
			local params = {}
			while not self:is(")") and not self:isType("eof") do
				params[#params + 1] = self:expectIdent()
				if not self:match(",") then break end
			end
			self:eat(")"); self:eat("=>")
			return self:parseArrowBody(params)
		end
	end
	return nil
end
function Parser:parseArrowBody(params)
	if self:is("{") then
		return { type = "FunctionExpr", params = params, body = self:parseBlock(), isArrow = true }
	end
	local expr = self:parseAssignment()
	return { type = "FunctionExpr", params = params, body = expr, isArrow = true, exprBody = true }
end
function Parser:parseAssignment()
	local arrow = self:tryArrow()
	if arrow then return arrow end
	local left = self:parseConditional()
	local t = self:peek()
	if t and ASSIGN_OPS[t.value] then
		self:next()
		local right = self:parseAssignment()
		return { type = "Assign", op = t.value, target = left, value = right }
	end
	return left
end
function Parser:parseConditional()
	local test = self:parseBinary(1)
	if self:match("?") then
		local cons = self:parseAssignment()
		self:eat(":")
		local alt = self:parseAssignment()
		return { type = "Conditional", test = test, consequent = cons, alternate = alt }
	end
	return test
end
function Parser:parseBinary(minPrec)
	local left = self:parseUnary()
	while true do
		local t = self:peek()
		local prec = t and BIN_PREC[t.value]
		if not prec or prec < minPrec then break end
		self:next()
		local right = self:parseBinary(prec + 1)
		left = { type = "Binary", op = t.value, left = left, right = right }
	end
	return left
end
function Parser:parseUnary()
	local t = self:peek()
	if not t then self:error("fim inesperado") end
	if t.value == "!" or t.value == "-" or t.value == "+" or t.value == "~" then
		self:next()
		return { type = "Unary", op = t.value, argument = self:parseUnary() }
	end
	if t.value == "typeof" or t.value == "void" then
		self:next()
		return { type = "Unary", op = t.value, argument = self:parseUnary() }
	end
	if t.value == "++" or t.value == "--" then
		self:next()
		return { type = "Update", op = t.value, prefix = true, target = self:parseUnary() }
	end
	if t.value == "new" then
		self:next()
		local callee = self:parsePrimary()
		while self:is(".") or self:is("[") do
			if self:match(".") then
				local prop = self:next()
				callee = { type = "Member", object = callee, property = { type = "Literal", value = prop.value }, computed = false }
			else
				self:next()
				local prop = self:parseExpression(); self:eat("]")
				callee = { type = "Member", object = callee, property = prop, computed = true }
			end
		end
		local args = {}
		if self:is("(") then args = self:parseArgs() end
		return { type = "New", callee = callee, args = args }
	end
	local expr = self:parseCallMember()
	local nxt = self:peek()
	if nxt and (nxt.value == "++" or nxt.value == "--") then
		self:next()
		return { type = "Update", op = nxt.value, prefix = false, target = expr }
	end
	return expr
end
function Parser:parseArgs()
	self:eat("(")
	local args = {}
	while not self:is(")") and not self:isType("eof") do
		args[#args + 1] = self:parseAssignment()
		if not self:match(",") then break end
	end
	self:eat(")")
	return args
end
function Parser:parseCallMember()
	local expr = self:parsePrimary()
	while true do
		local t = self:peek()
		if not t then break end
		if t.value == "." then
			self:next()
			local prop = self:next()
			if not prop or (prop.type ~= "ident" and prop.type ~= "keyword") then self:error("nome de propriedade esperado") end
			expr = { type = "Member", object = expr, property = { type = "Literal", value = prop.value }, computed = false }
		elseif t.value == "[" then
			self:next()
			local prop = self:parseExpression()
			self:eat("]")
			expr = { type = "Member", object = expr, property = prop, computed = true }
		elseif t.value == "(" then
			local args = self:parseArgs()
			expr = { type = "Call", callee = expr, args = args }
		else
			break
		end
	end
	return expr
end
function Parser:parsePrimary()
	local t = self:next()
	if not t then self:error("fim inesperado") end
	if t.type == "num" or t.type == "str" then return { type = "Literal", value = t.value } end
	if t.type == "template" then
		local parts = {}
		for _, p in ipairs(t.parts) do
			if p.expr then
				local sub = newParser(p.expr)
				local expr = sub:parseExpression()
				if sub:peek() and sub:peek().type ~= "eof" then error({ __parse = true, message = "template literal invalido" }, 0) end
				parts[#parts + 1] = { expr = expr }
			elseif p.text and p.text ~= "" then
				parts[#parts + 1] = { text = p.text }
			end
		end
		return { type = "Template", parts = parts }
	end
	if t.value == "true" then return { type = "Literal", value = true } end
	if t.value == "false" then return { type = "Literal", value = false } end
	if t.value == "null" or t.value == "undefined" then return { type = "Literal", nilValue = true } end
	if t.value == "this" then return { type = "Identifier", name = "this" } end
	if t.type == "ident" then return { type = "Identifier", name = t.value } end
	if t.value == "(" then
		local e = self:parseExpression()
		self:eat(")")
		return e
	end
	if t.value == "[" then
		local elements = {}
		while not self:is("]") and not self:isType("eof") do
			if self:is(",") then elements[#elements + 1] = { type = "Literal", nilValue = true } else elements[#elements + 1] = self:parseAssignment() end
			if not self:match(",") then break end
		end
		self:eat("]")
		return { type = "ArrayLiteral", elements = elements }
	end
	if t.value == "{" then
		local props = {}
		while not self:is("}") and not self:isType("eof") do
			local kt = self:next()
			local key
			if kt.type == "ident" or kt.type == "keyword" or kt.type == "str" then key = kt.value
			elseif kt.type == "num" then key = tostring(kt.value)
			else self:error("chave de objeto invalida") end
			local val
			if self:match(":") then val = self:parseAssignment()
			else val = { type = "Identifier", name = key } end
			props[#props + 1] = { key = key, value = val }
			if not self:match(",") then break end
		end
		self:eat("}")
		return { type = "ObjectLiteral", props = props }
	end
	if t.value == "function" then
		local name = nil
		if self:peek() and self:peek().type == "ident" then name = self:next().value end
		local params = self:parseParams()
		local body = self:parseBlock()
		return { type = "FunctionExpr", name = name, params = params, body = body }
	end
	self:error("token inesperado '" .. tostring(t.value) .. "'")
end

-- Values & helpers -----------------------------------------------------------
local ARRAY_MT = { __js = "array" }
local FN_MT = { __js = "fn" }
local function isArray(v) return type(v) == "table" and getmetatable(v) == ARRAY_MT end
local function isFn(v) return type(v) == "table" and getmetatable(v) == FN_MT end
local function isHost(v) return type(v) == "table" and v.__host ~= nil end
local function newArray(items)
	local a = items and { n = #items } or { n = 0 }
	if items then for i = 1, #items do a[i] = items[i] end end
	return setmetatable(a, ARRAY_MT)
end
local function native(cb) return setmetatable({ native = cb }, FN_MT) end
local function jsError(msg) error({ __jserr = true, message = msg }, 0) end

local function truthy(v) return not (v == nil or v == false) end
local function jsTypeof(v)
	if v == nil then return "undefined" end
	local ty = type(v)
	if ty == "boolean" then return "boolean" end
	if ty == "number" then return "number" end
	if ty == "string" then return "string" end
	if isFn(v) then return "function" end
	return "object"
end
local function numToStr(v)
	if v ~= v then return "NaN" end
	if v == math.huge then return "Infinity" elseif v == -math.huge then return "-Infinity" end
	if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%.0f", v) end
	return (string.format("%.14g", v))
end
local function jsToStr(v)
	local ty = type(v)
	if v == nil then return "undefined" end
	if ty == "string" then return v end
	if ty == "boolean" then return v and "true" or "false" end
	if ty == "number" then return numToStr(v) end
	if isArray(v) then
		local parts = {}
		for i = 1, v.n do parts[i] = v[i] == nil and "" or jsToStr(v[i]) end
		return table.concat(parts, ",")
	end
	if isFn(v) then return "function () { [TinyJS] }" end
	if isHost(v) then return "[object " .. tostring(v.__host) .. "]" end
	return "[object Object]"
end
local function jsDisplay(v, depth)
	depth = depth or 0
	if v == nil then return "undefined" end
	local ty = type(v)
	if ty == "string" then return depth == 0 and v or ('"' .. v .. '"') end
	if ty == "number" or ty == "boolean" then return jsToStr(v) end
	if isFn(v) then return "[Function " .. tostring(v.name or "anonymous") .. "]" end
	if isArray(v) then
		if depth > 2 then return "[...]" end
		local parts = {}
		for i = 1, math.min(v.n, 30) do parts[i] = jsDisplay(v[i], depth + 1) end
		return "[ " .. table.concat(parts, ", ") .. " ]"
	end
	if isHost(v) then
		if v.__host == "element" then return "<" .. tostring(v.ref.tag) .. (v.ref.id and (' id="' .. v.ref.id .. '"') or "") .. ">" end
		return "[object " .. tostring(v.__host) .. "]"
	end
	if depth > 2 then return "{...}" end
	local parts = {}
	for k, val in pairs(v) do
		if not tostring(k):match("^__") then parts[#parts + 1] = tostring(k) .. ": " .. jsDisplay(val, depth + 1) end
	end
	return "{ " .. table.concat(parts, ", ") .. " }"
end
local function isNumericKey(k)
	if type(k) == "number" then return true end
	if type(k) == "string" and k:match("^%-?%d+$") then return true end
	return false
end
local function toNum(v)
	if type(v) == "number" then return v end
	if type(v) == "boolean" then return v and 1 or 0 end
	if v == nil then return 0 end
	if type(v) == "string" then local n = tonumber(v:match("^%s*(%-?[%d%.]+)")); return n or 0 end
	return 0
end
local function toInt(v) return math.floor(toNum(v)) end
local function strictEq(a, b)
	if a == nil or b == nil then return a == nil and b == nil end
	if type(a) ~= type(b) then return false end
	if type(a) == "table" then return a == b end
	return a == b
end
local function looseEq(a, b)
	if strictEq(a, b) then return true end
	if (a == nil and b == nil) then return true end
	if type(a) == "number" and type(b) == "string" then return a == (tonumber(b) or 0 / 0) end
	if type(a) == "string" and type(b) == "number" then return (tonumber(a) or 0 / 0) == b end
	if type(a) == "boolean" then return looseEq(toNum(a), b) end
	if type(b) == "boolean" then return looseEq(a, toNum(b)) end
	return false
end

-- Environments ---------------------------------------------------------------
local function newEnv(parent) return { vars = {}, parent = parent } end
local function envGet(env, name)
	local e = env
	while e do
		local v = e.vars[name]
		if v ~= nil then return v end
		e = e.parent
	end
	return nil
end
local function envSet(env, name, val)
	local e = env
	while e do
		if e.vars[name] ~= nil or (e.root and e.vars[name] ~= nil) then e.vars[name] = val; return end
		e = e.parent
	end
	-- Assignment to an undeclared variable creates a global.
	local r = env
	while r.parent do r = r.parent end
	r.vars[name] = val
end
local function envDeclare(env, name, val) env.vars[name] = val end

-- Runtime object -------------------------------------------------------------
local Runtime = {}
Runtime.__index = Runtime

local evalExpr, execStmt, execBlock, callValue, getRef, getMember, setMember

local function markDirty(rt) rt.dirty = true end

local function makeUserFn(node, env, name)
	return setmetatable({ params = node.params or {}, body = node.body, env = env, isArrow = node.isArrow, exprBody = node.exprBody, name = name or node.name }, FN_MT)
end

local function elementHost(el)
	if not el._host then el._host = { __host = "element", ref = el } end
	return el._host
end

local function addListener(el, evType, cb)
	if not el.listeners then el.listeners = {} end
	el.listeners[evType] = el.listeners[evType] or {}
	table.insert(el.listeners[evType], cb)
end

local function removeListener(el, evType, cb)
	local list = el.listeners and el.listeners[evType]
	if not list then return end
	for i = #list, 1, -1 do if list[i] == cb then table.remove(list, i) end end
end

local function setClassesFromString(el, str)
	el.classes = {}; el.classOrder = {}
	for w in tostring(str):gmatch("%S+") do
		if not el.classes[w] then el.classes[w] = true; el.classOrder[#el.classOrder + 1] = w end
	end
end

local function newNodeTag(tag, rt)
	tag = tostring(tag or "div"):lower()
	local el = {
		tag = tag, kind = "para", jsCreated = true, classes = {}, classOrder = {}, style = {}, listeners = {},
		children = {}, attrs = {}, parent = nil, text = "", runs = nil,
	}
	if tag == "input" then
		el.kind = "input"; el.inputType = "text"; el.value = ""; el.checked = false; el.placeholder = ""
	elseif tag == "button" then
		el.kind = "button"; el.inputType = "button"; el.label = ""; el.text = ""
	elseif tag == "textarea" then
		el.kind = "textarea"; el.value = ""; el.placeholder = ""
	elseif tag == "select" then
		el.kind = "select"; el.options = {}; el.value = nil
	elseif tag == "ul" or tag == "ol" then
		el.kind = "list"
	elseif tag == "img" then
		el.kind = "image"
	elseif tag == "hr" then
		el.kind = "hr"
	elseif tag == "pre" then
		el.kind = "pre"
	end
	return el
end

local function setElementText(el, val)
	local text = val == nil and "" or jsToStr(val)
	el.children = {}
	el.text = text
	el.contentReplaced = true
	el.runs = nil
end

local function parseHtmlInto(parentEl, html, rt)
	-- tiny innerHTML parser: text + a few inline tags (b, strong, i, em, u, s, code, a, br, span)
	local nodes = {}
	local stack = { { children = nodes } }
	local tagMeta = { b = { bold = true }, strong = { bold = true }, i = { italic = true }, em = { italic = true }, u = { underline = true }, s = { strike = true }, code = { code = true } }
	local i, n = 1, #html
	local function appendText(txt)
		if txt == "" then return end
		local top = stack[#stack]
		if top.el and (top.el.tag == "b" or top.el.tag == "strong") then top.el.style.fontWeight = "bold"
		elseif top.el and (top.el.tag == "i" or top.el.tag == "em") then top.el.style.fontStyle = "italic"
		elseif top.el and top.el.tag == "u" then top.el.style.textDecoration = "underline"
		elseif top.el and top.el.tag == "code" then top.el.style.fontFamily = "monospace"; top.el.kind = "para" end
		if top.el then
			top.el.text = (top.el.text or "") .. txt
			if top.el.tag == "code" then top.el.style.fontFamily = "monospace" end
		else
			top.children[#top.children + 1] = { isText = true, text = txt }
		end
	end
	while i <= n do
		local lt = html:find("<", i, true)
		if not lt then appendText(html:sub(i)); break end
		if lt > i then appendText(html:sub(i, lt - 1)) end
		local gt = html:find(">", lt, true)
		if not gt then break end
		local raw = html:sub(lt + 1, gt - 1)
		if raw:sub(1, 1) == "/" then
			if #stack > 1 then table.remove(stack) end
		elseif raw:sub(1, 1) ~= "!" then
			local selfClose = raw:sub(-1) == "/"
			local tag = raw:match("^%s*([%w%-]+)")
			if tag then
				tag = tag:lower()
				if tag == "br" then
					local top = stack[#stack]
					if top.el then top.el.text = (top.el.text or "") .. "\n" else top.children[#top.children + 1] = { isText = true, text = "\n" } end
				else
					local el = newNodeTag(tag == "a" and "a" or "span", rt)
					el.tag = tag
					el.text = ""
					local href = raw:match('href%s*=%s*"([^"]*)"') or raw:match("href%s*=%s*'([^']*)'")
					if tag == "a" and href then el.attrs.href = href; el.href = href; el.style.color = "#60a5fa"; el.style.textDecoration = "underline" end
					local top = stack[#stack]
					el.parent = top.el
					top.children[#top.children + 1] = el
					if tag == "code" then el.style.fontFamily = "monospace" end
					if not selfClose and tag ~= "br" and tag ~= "img" then table.insert(stack, { el = el, children = el.children }) end
				end
			end
		end
		i = gt + 1
	end
	parentEl.children = nodes
	for _, nd in ipairs(nodes) do if not nd.isText then nd.parent = parentEl end end
	parentEl.text = nil
	parentEl.contentReplaced = true
	parentEl.runs = nil
	return nodes
end

-- String / array methods ------------------------------------------------------
local function strMethod(rt, s, name)
	if name == "charAt" then return native(function(_, a) local idx = toInt(a[1]) + 1; return s:sub(idx, idx) end) end
	if name == "charCodeAt" then return native(function(_, a) local idx = toInt(a[1]) + 1; return s:byte(idx) or 0 end) end
	if name == "indexOf" then return native(function(_, a) local start = a[2] and (toInt(a[2]) + 1) or 1; local f = s:find(jsToStr(a[1]), start, true); return f and (f - 1) or -1 end) end
	if name == "lastIndexOf" then return native(function(_, a) local needle = jsToStr(a[1]); local found = nil; local start = 1; while true do local f = s:find(needle, start, true); if not f then break end; found = f; start = f + 1 end; return found and (found - 1) or -1 end) end
	if name == "includes" then return native(function(_, a) return s:find(jsToStr(a[1]), 1, true) ~= nil end) end
	if name == "startsWith" then return native(function(_, a) return s:sub(1, #jsToStr(a[1])) == jsToStr(a[1]) end) end
	if name == "endsWith" then return native(function(_, a) local n = jsToStr(a[1]); return n == "" or s:sub(-#n) == n end) end
	if name == "slice" then return native(function(_, a) local len = #s; local i = a[1] ~= nil and toInt(a[1]) or 0; local j = a[2] ~= nil and toInt(a[2]) or len; if i < 0 then i = len + i end; if j < 0 then j = len + j end; i = math.clamp(i, 0, len); j = math.clamp(j, 0, len); if j <= i then return "" end; return s:sub(i + 1, j) end) end
	if name == "substring" then return native(function(_, a) local len = #s; local i = math.clamp(a[1] ~= nil and toInt(a[1]) or 0, 0, len); local j = a[2] ~= nil and math.clamp(toInt(a[2]), 0, len) or len; if i > j then i, j = j, i end; return s:sub(i + 1, j) end) end
	if name == "substr" then return native(function(_, a) local i = a[1] ~= nil and toInt(a[1]) or 0; if i < 0 then i = #s + i end; local count = a[2] ~= nil and toInt(a[2]) or (#s - i); return s:sub(i + 1, i + count) end) end
	if name == "toUpperCase" then return native(function() return s:upper() end) end
	if name == "toLowerCase" then return native(function() return s:lower() end) end
	if name == "trim" then return native(function() return s:match("^%s*(.-)%s*$") end) end
	if name == "trimStart" then return native(function() return s:gsub("^%s+", "") end) end
	if name == "trimEnd" then return native(function() return s:gsub("%s+$", "") end) end
	if name == "split" then return native(function(_, a)
		local sep = a[1]
		local out = {}
		if sep == nil then out[1] = s
		elseif type(sep) == "string" and sep == "" then for i = 1, #s do out[i] = s:sub(i, i) end
		elseif type(sep) == "string" then local start = 1; while true do local f = s:find(sep, start, true); if not f then out[#out + 1] = s:sub(start); break end; out[#out + 1] = s:sub(start, f - 1); start = f + #sep end
		else out[1] = s end
		return newArray(out)
	end) end
	if name == "replace" then return native(function(_, a) local from, to = jsToStr(a[1]), jsToStr(a[2]); local f = s:find(from, 1, true); if not f then return s end; return s:sub(1, f - 1) .. to .. s:sub(f + #from) end) end
	if name == "replaceAll" then return native(function(_, a) return (s:gsub(jsToStr(a[1]):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%1"), (jsToStr(a[2]):gsub("%%", "%%%%")))) end) end
	if name == "repeat" then return native(function(_, a) return s:rep(math.max(0, toInt(a[1]))) end) end
	if name == "concat" then return native(function(_, a) local out = s; for _, v in ipairs(a) do out = out .. jsToStr(v) end; return out end) end
	if name == "toString" then return native(function() return s end) end
	if name == "padStart" then return native(function(_, a) local target = toInt(a[1]); local pad = a[2] ~= nil and jsToStr(a[2]) or " "; if #s >= target or pad == "" then return s end; local need = target - #s; local p = pad:rep(math.ceil(need / #pad)):sub(1, need); return p .. s end) end
	if name == "padEnd" then return native(function(_, a) local target = toInt(a[1]); local pad = a[2] ~= nil and jsToStr(a[2]) or " "; if #s >= target or pad == "" then return s end; local need = target - #s; local p = pad:rep(math.ceil(need / #pad)):sub(1, need); return s .. p end) end
	return nil
end

local function arrayMethod(rt, arr, name)
	if name == "push" then return native(function(_, a) for _, v in ipairs(a) do arr.n += 1; arr[arr.n] = v end; return arr.n end) end
	if name == "pop" then return native(function() if arr.n == 0 then return nil end; local v = arr[arr.n]; arr[arr.n] = nil; arr.n -= 1; return v end) end
	if name == "shift" then return native(function() if arr.n == 0 then return nil end; local v = arr[1]; table.remove(arr, 1); arr.n -= 1; return v end) end
	if name == "unshift" then return native(function(_, a) for i = #a, 1, -1 do table.insert(arr, 1, a[i]); arr.n += 1 end; return arr.n end) end
	if name == "join" then return native(function(_, a) local sep = a[1] ~= nil and jsToStr(a[1]) or ","; local parts = {}; for i = 1, arr.n do parts[i] = arr[i] == nil and "" or jsToStr(arr[i]) end; return table.concat(parts, sep) end) end
	if name == "indexOf" then return native(function(_, a) for i = 1, arr.n do if strictEq(arr[i], a[1]) then return i - 1 end end; return -1 end) end
	if name == "includes" then return native(function(_, a) for i = 1, arr.n do if strictEq(arr[i], a[1]) then return true end end; return false end) end
	if name == "slice" then return native(function(_, a)
		local len = arr.n
		local i = a[1] ~= nil and toInt(a[1]) or 0; local j = a[2] ~= nil and toInt(a[2]) or len
		if i < 0 then i = len + i end; if j < 0 then j = len + j end
		i = math.clamp(i, 0, len); j = math.clamp(j, 0, len)
		local out = {}
		for k = i + 1, j do out[#out + 1] = arr[k] end
		return newArray(out)
	end) end
	if name == "splice" then return native(function(_, a)
		local idx = toInt(a[1]); if idx < 0 then idx = arr.n + idx end; idx = math.clamp(idx, 0, arr.n)
		local del = a[2] ~= nil and math.max(0, toInt(a[2])) or (arr.n - idx)
		local removed = {}
		for k = idx + 1, math.min(arr.n, idx + del) do removed[#removed + 1] = arr[k] end
		local newArr = {}
		for k = 1, idx do newArr[#newArr + 1] = arr[k] end
		for k = 3, #a do newArr[#newArr + 1] = a[k] end
		for k = idx + del + 1, arr.n do newArr[#newArr + 1] = arr[k] end
		for k = 1, arr.n do arr[k] = nil end
		for k = 1, #newArr do arr[k] = newArr[k] end
		arr.n = #newArr
		return newArray(removed)
	end) end
	if name == "concat" then return native(function(_, a) local out = {}; for i = 1, arr.n do out[#out + 1] = arr[i] end; for _, v in ipairs(a) do if isArray(v) then for i = 1, v.n do out[#out + 1] = v[i] end else out[#out + 1] = v end end; return newArray(out) end) end
	if name == "reverse" then return native(function() local i, j = 1, arr.n; while i < j do arr[i], arr[j] = arr[j], arr[i]; i += 1; j -= 1 end; return arr end) end
	if name == "forEach" then return native(function(_, a)
		local cb, thisArg = a[1], a[2]
		for i = 1, arr.n do callValue(rt, cb, thisArg, { arr[i], i - 1, arr }) end
	end) end
	if name == "map" then return native(function(_, a)
		local cb, thisArg = a[1], a[2]; local out = {}
		for i = 1, arr.n do out[i] = callValue(rt, cb, thisArg, { arr[i], i - 1, arr }) end
		return newArray(out)
	end) end
	if name == "filter" then return native(function(_, a)
		local cb, thisArg = a[1], a[2]; local out = {}
		for i = 1, arr.n do if truthy(callValue(rt, cb, thisArg, { arr[i], i - 1, arr })) then out[#out + 1] = arr[i] end end
		return newArray(out)
	end) end
	if name == "find" then return native(function(_, a) local cb, thisArg = a[1], a[2]; for i = 1, arr.n do if truthy(callValue(rt, cb, thisArg, { arr[i], i - 1, arr })) then return arr[i] end end; return nil end) end
	if name == "findIndex" then return native(function(_, a) local cb, thisArg = a[1], a[2]; for i = 1, arr.n do if truthy(callValue(rt, cb, thisArg, { arr[i], i - 1, arr })) then return i - 1 end end; return -1 end) end
	if name == "some" then return native(function(_, a) local cb, thisArg = a[1], a[2]; for i = 1, arr.n do if truthy(callValue(rt, cb, thisArg, { arr[i], i - 1, arr })) then return true end end; return false end) end
	if name == "every" then return native(function(_, a) local cb, thisArg = a[1], a[2]; for i = 1, arr.n do if not truthy(callValue(rt, cb, thisArg, { arr[i], i - 1, arr })) then return false end end; return true end) end
	if name == "reduce" then return native(function(_, a)
		local cb = a[1]; local acc = a[2]; local start = 1
		if acc == nil then acc = arr[1]; start = 2 end
		for i = start, arr.n do acc = callValue(rt, cb, nil, { acc, arr[i], i - 1, arr }) end
		return acc
	end) end
	if name == "toString" then return native(function() return jsToStr(arr) end) end
	return nil
end

-- Host property access ---------------------------------------------------------
local function hostGet(rt, obj, key)
	local kind = obj.__host
	if kind == "element" then
		local el = obj.ref
		if key == "tagName" or key == "nodeName" then return (el.tag or "div"):upper() end
		if key == "id" then return el.id or "" end
		if key == "className" then return table.concat(el.classOrder or {}, " ") end
		if key == "textContent" or key == "innerText" then return Renderer.domText(el) end
		if key == "innerHTML" then return Renderer.domText(el) end
		if key == "value" then
			if el.kind == "select" or el.kind == "input" or el.kind == "textarea" then return el.value or "" end
			return el.value
		end
		if key == "checked" then return el.checked == true end
		if key == "children" then
			local out = {}
			for _, c in ipairs(el.children or {}) do if not c.isText then out[#out + 1] = elementHost(c) end end
			return newArray(out)
		end
		if key == "childNodes" then
			local out = {}
			for _, c in ipairs(el.children or {}) do out[#out + 1] = c.isText and c or elementHost(c) end
			return newArray(out)
		end
		if key == "firstChild" then local c = (el.children or {})[1]; return c and (c.isText and c or elementHost(c)) or nil end
		if key == "lastChild" then local ch = el.children or {}; local c = ch[#ch]; return c and (c.isText and c or elementHost(c)) or nil end
		if key == "parentNode" or key == "parentElement" then return el.parent and elementHost(el.parent) or nil end
		if key == "style" then return { __host = "style", ref = el } end
		if key == "classList" then return { __host = "classList", ref = el } end
		if key == "href" or key == "src" or key == "title" or key == "alt" or key == "placeholder" or key == "name" or key == "type" then
			return (el.attrs and el.attrs[key]) or el[key] or ""
		end
		if key == "disabled" then return (el.attrs and el.attrs.disabled == "true") or el.disabled or false end
		if key == "selectedIndex" then
			if el.options then for i, o in ipairs(el.options) do if o.value == el.value then return i - 1 end end end
			return -1
		end
		if key == "addEventListener" then return native(function(_, a) if isFn(a[2]) then addListener(el, tostring(a[1]), a[2]) end end) end
		if key == "removeEventListener" then return native(function(_, a) removeListener(el, tostring(a[1]), a[2]) end) end
		if key == "appendChild" then return native(function(_, a)
			local child = a[1]
			if type(child) ~= "table" then return child end
			if isHost(child) and child.__host == "element" then child = child.ref end
			child.parent = el
			el.children = el.children or {}
			el.children[#el.children + 1] = child
			if el.kind == "select" and child.tag == "option" then
				el.options = el.options or {}
				el.options[#el.options + 1] = { value = child.attrs.value or Renderer.domText(child), label = Renderer.domText(child), selected = nil }
				if el.value == nil then el.value = el.options[1].value end
			end
			markDirty(rt)
			return elementHost(child)
		end) end
		if key == "removeChild" then return native(function(_, a)
			local child = a[1]; if isHost(child) then child = child.ref end
			for i, c in ipairs(el.children or {}) do if c == child then table.remove(el.children, i); child.parent = nil; markDirty(rt); return elementHost(child) end end
			return nil
		end) end
		if key == "insertBefore" then return native(function(_, a)
			local child = a[1]; if isHost(child) then child = child.ref end
			local refc = a[2]; if isHost(refc) then refc = refc.ref end
			el.children = el.children or {}
			child.parent = el
			local idx = #el.children + 1
			if refc then for i, c in ipairs(el.children) do if c == refc then idx = i; break end end end
			table.insert(el.children, idx, child)
			markDirty(rt)
			return elementHost(child)
		end) end
		if key == "remove" then return native(function() local p = el.parent; if p and p.children then for i, c in ipairs(p.children) do if c == el then table.remove(p.children, i); break end end; el.parent = nil; markDirty(rt) end end) end
		if key == "setAttribute" then return native(function(_, a)
			local k, v = tostring(a[1]), jsToStr(a[2])
			el.attrs[k] = v
			if k == "id" then el.id = v
			elseif k == "class" then setClassesFromString(el, v)
			elseif k == "value" then el.value = v
			elseif k == "checked" then el.checked = truthy(a[2]) or v == "checked"
			elseif k == "href" then el.href = v
			elseif k == "src" then el.src = v
			elseif k == "type" and el.kind == "input" then el.inputType = (v == "checkbox" or v == "radio") and v or (el.inputType or "text"); if v == "checkbox" or v == "radio" then el.kind = "check" end
			elseif k == "style" then
				for decl in v:gmatch("[^;]+") do local p, val = decl:match("^%s*([%w%-]+)%s*:%s*(.-)%s*$"); if p then el.style[propToCamel(p)] = val end end
			end
			markDirty(rt)
		end) end
		if key == "getAttribute" then return native(function(_, a) local v = el.attrs[tostring(a[1])]; return v end) end
		if key == "hasAttribute" then return native(function(_, a) return el.attrs[tostring(a[1])] ~= nil end) end
		if key == "removeAttribute" then return native(function(_, a) el.attrs[tostring(a[1])] = nil; markDirty(rt) end) end
		if key == "querySelector" then return native(function(_, a) local found = Renderer.querySelector(el, jsToStr(a[1])); return found and elementHost(found) or nil end) end
		if key == "querySelectorAll" then return native(function(_, a)
			local all = Renderer.queryAll(el, jsToStr(a[1])); local out = {}
			for _, nd in ipairs(all) do out[#out + 1] = table.unpack and elementHost(nd) or elementHost(nd) end
			return newArray(out)
		end) end
		if key == "matches" then return native(function(_, a) local all = Renderer.queryAll(el.parent or el, jsToStr(a[1])); for _, nd in ipairs(all) do if nd == el then return true end end; return false end) end
		if key == "contains" then return native(function(_, a) local other = a[1]; if isHost(other) and other.__host == "element" then other = other.ref end; local function scan(n) for _, c in ipairs(n.children or {}) do if c == other then return true end; if not c.isText and scan(c) then return true end end; return false end; return scan(el) end) end
		if key == "click" then return native(function() rt:dispatch(el, "click", {}) end) end
		if key == "focus" or key == "blur" or key == "scrollIntoView" then return native(function() end) end
		if key == "getBoundingClientRect" then return native(function() return { top = 0, left = 0, width = 0, height = 0, right = 0, bottom = 0 } end) end
		if key == "onclick" or key == "oninput" or key == "onchange" or key == "onsubmit" then return nil end
		return nil
	elseif kind == "style" then
		local el = obj.ref
		if key == "cssText" then
			local parts = {}
			for k, v in pairs(el.style) do parts[#parts + 1] = k .. ": " .. jsToStr(v) end
			return table.concat(parts, "; ")
		end
		local v = el.style[key]
		return v ~= nil and v or ""
	elseif kind == "classList" then
		local el = obj.ref
		if key == "add" then return native(function(_, a) for _, c in ipairs(a) do c = jsToStr(c); if not el.classes[c] then el.classes[c] = true; el.classOrder[#el.classOrder + 1] = c end end; markDirty(rt) end) end
		if key == "remove" then return native(function(_, a) for _, c in ipairs(a) do c = jsToStr(c); if el.classes[c] then el.classes[c] = nil; for i, x in ipairs(el.classOrder) do if x == c then table.remove(el.classOrder, i); break end end end end; markDirty(rt) end) end
		if key == "contains" then return native(function(_, a) return el.classes[jsToStr(a[1])] == true end) end
		if key == "toggle" then return native(function(_, a)
			local c = jsToStr(a[1]); local has = el.classes[c] == true
			local target = has
			if a[2] ~= nil then target = truthy(a[2]) else target = not has end
			if target and not has then el.classes[c] = true; el.classOrder[#el.classOrder + 1] = c
			elseif not target and has then el.classes[c] = nil; for i, x in ipairs(el.classOrder) do if x == c then table.remove(el.classOrder, i); break end end end
			markDirty(rt)
			return target
		end) end
		if key == "toString" then return native(function() return table.concat(el.classOrder, " ") end) end
		return nil
	elseif kind == "console" then
		if key == "log" or key == "info" or key == "debug" then return native(function(_, a) rt:log("log", a) end) end
		if key == "warn" then return native(function(_, a) rt:log("warn", a) end) end
		if key == "error" then return native(function(_, a) rt:log("error", a) end) end
		return nil
	elseif kind == "document" then
		if key == "getElementById" then return native(function(_, a)
			local id = jsToStr(a[1])
			local function scan(n)
				if not n.isText and n.id == id then return n end
				for _, c in ipairs(n.children or {}) do local f = scan(c); if f then return f end end
				return nil
			end
			local found = scan(rt.root)
			return found and elementHost(found) or nil
		end) end
		if key == "querySelector" then return native(function(_, a) local f = Renderer.querySelector(rt.root, jsToStr(a[1])); return f and elementHost(f) or nil end) end
		if key == "querySelectorAll" then return native(function(_, a) local all = Renderer.queryAll(rt.root, jsToStr(a[1])); local out = {}; for i, nd in ipairs(all) do out[i] = elementHost(nd) end; return newArray(out) end) end
		if key == "createElement" then return native(function(_, a) return elementHost(newNodeTag(jsToStr(a[1]), rt)) end) end
		if key == "createTextNode" then return native(function(_, a) return { isText = true, text = jsToStr(a[1]), parent = nil } end) end
		if key == "body" or key == "documentElement" then return elementHost(rt.root) end
		if key == "title" then return rt.title end
		if key == "readyState" then return "complete" end
		if key == "addEventListener" then return native(function(_, a)
			local ev = tostring(a[1])
			if ev == "DOMContentLoaded" and isFn(a[2]) then rt.domReadyListeners[#rt.domReadyListeners + 1] = a[2] end
		end) end
		return nil
	elseif kind == "window" then
		if key == "document" then return rt.documentHost end
		if key == "console" then return rt.consoleHost end
		if key == "localStorage" or key == "sessionStorage" then return rt.storageHost end
		if key == "location" then return rt.locationHost end
		if key == "setTimeout" then return rt.setTimeoutFn end
		if key == "clearTimeout" then return rt.clearTimeoutFn end
		if key == "setInterval" then return rt.setIntervalFn end
		if key == "clearInterval" then return rt.clearIntervalFn end
		if key == "alert" then return rt.alertFn end
		if key == "addEventListener" then return native(function(_, a) if tostring(a[1]) == "load" and isFn(a[2]) then rt.loadListeners[#rt.loadListeners + 1] = a[2] end end) end
		if key == "innerWidth" then return 1280 end
		if key == "innerHeight" then return 720 end
		return nil
	elseif kind == "location" then
		local u = rt.url or ""
		if key == "href" then return u end
		if key == "host" or key == "hostname" then return u:match("^%a+://([^/]+)") or "" end
		if key == "protocol" then return (u:match("^(%a+):") or "https") .. ":" end
		if key == "pathname" then local p = u:match("^%a+://[^/]+(/[^?#]*)") or "/"; return p end
		if key == "search" then local q = u:match("%?([^#]*)"); return q and ("?" .. q) or "" end
		if key == "hash" then local h = u:match("#(.*)$"); return h and ("#" .. h) or "" end
		if key == "toString" then return native(function() return u end) end
		return nil
	elseif kind == "storage" then
		if key == "getItem" then return native(function(_, a) local k = jsToStr(a[1]); local v = rt.storage[k]; return v end) end
		if key == "setItem" then return native(function(_, a) rt.storage[jsToStr(a[1])] = jsToStr(a[2]) end) end
		if key == "removeItem" then return native(function(_, a) rt.storage[jsToStr(a[1])] = nil end) end
		if key == "clear" then return native(function() rt.storage = {} end) end
		return nil
	elseif kind == "json" then
		if key == "stringify" then return native(function(_, a)
			local function enc(v, depth)
				if depth > 8 then return "null" end
				if v == nil then return "null" end
				local ty = type(v)
				if ty == "string" then return '"' .. v:gsub('[%c"\\]', function(c) if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" elseif c == "\n" then return "\\n" elseif c == "\t" then return "\\t" else return "" end end) .. '"' end
				if ty == "number" then if v ~= v or v == math.huge or v == -math.huge then return "null" end; return numToStr(v) end
				if ty == "boolean" then return v and "true" or "false" end
				if isArray(v) then local parts = {}; for i = 1, v.n do parts[i] = enc(v[i], depth + 1) end; return "[" .. table.concat(parts, ",") .. "]" end
				if isFn(v) or isHost(v) then return "null" end
				local parts = {}
				for k, val in pairs(v) do if not tostring(k):match("^__") and type(val) ~= "function" then parts[#parts + 1] = enc(tostring(k), depth + 1) .. ":" .. enc(val, depth + 1) end end
				return "{" .. table.concat(parts, ",") .. "}"
			end
			return enc(a[1], 0)
		end) end
		if key == "parse" then return native(function(_, a)
			local s = jsToStr(a[1])
			local pos = 1
			local function skip() pos = s:find("%S", pos) or (#s + 1) end
			local parseVal
			local function parseStr()
				pos += 1
				local buf = {}
				while pos <= #s do
					local c = s:sub(pos, pos)
					if c == '"' then pos += 1; break
					elseif c == "\\" then local nx = s:sub(pos + 1, pos + 1); buf[#buf + 1] = ESCAPES[nx] or nx; pos += 2
					else buf[#buf + 1] = c; pos += 1 end
				end
				return table.concat(buf)
			end
			parseVal = function()
				skip()
				local c = s:sub(pos, pos)
				if c == "{" then
					pos += 1; local obj = {}; skip()
					if s:sub(pos, pos) == "}" then pos += 1; return obj end
					while true do
						skip(); local key = parseStr(); skip(); if s:sub(pos, pos) == ":" then pos += 1 end
						obj[key] = parseVal(); skip()
						local sep = s:sub(pos, pos)
						if sep == "," then pos += 1
						elseif sep == "}" then pos += 1; break
						else break end
					end
					return obj
				elseif c == "[" then
					pos += 1; local arr = {}; skip()
					if s:sub(pos, pos) == "]" then pos += 1; return newArray(arr) end
					while true do
						arr[#arr + 1] = parseVal(); skip()
						local sep = s:sub(pos, pos)
						if sep == "," then pos += 1
						elseif sep == "]" then pos += 1; break
						else break end
					end
					return newArray(arr)
				elseif c == '"' then return parseStr()
				elseif s:sub(pos, pos + 3) == "true" then pos += 4; return true
				elseif s:sub(pos, pos + 4) == "false" then pos += 5; return false
				elseif s:sub(pos, pos + 3) == "null" then pos += 4; return nil
				else
					local num = s:match("^%-?[%d%.]+[eE]?[%+%-]?%d*", pos) or "0"
					pos += #num
					return tonumber(num) or 0
				end
			end
			return parseVal()
		end) end
		return nil
	end
	return nil
end

local function propToCamel(p) return (p:gsub("%-(%w)", function(c) return c:upper() end)) end
local function camelToProp(k) return (k:gsub("(%u)", function(c) return "-" .. c:lower() end)) end

local function hostSet(rt, obj, key, val)
	local kind = obj.__host
	if kind == "element" then
		local el = obj.ref
		if key == "id" then el.id = jsToStr(val); el.attrs.id = el.id; markDirty(rt)
		elseif key == "className" or key == "class" then setClassesFromString(el, jsToStr(val)); markDirty(rt)
		elseif key == "textContent" or key == "innerText" then setElementText(el, val); markDirty(rt)
		elseif key == "innerHTML" then parseHtmlInto(el, jsToStr(val), rt); markDirty(rt)
		elseif key == "value" then el.value = jsToStr(val); markDirty(rt)
		elseif key == "checked" then
			local newVal = truthy(val)
			if newVal and el.kind == "check" and el.inputType == "radio" then
				local function scan(n)
					if n.isText then return end
					if n ~= el and n.kind == "check" and n.inputType == "radio" and n.name == el.name and (n.formId or "") == (el.formId or "") then n.checked = false end
					for _, c in ipairs(n.children or {}) do scan(c) end
				end
				scan(rt.root)
			end
			el.checked = newVal; markDirty(rt)
		elseif key == "disabled" then el.attrs.disabled = truthy(val) and "true" or nil; markDirty(rt)
		elseif key == "href" or key == "src" or key == "title" or key == "alt" or key == "placeholder" or key == "name" or key == "type" then
			el.attrs[key] = jsToStr(val); el[key] = jsToStr(val); markDirty(rt)
			if key == "type" and el.tag == "input" then
				local v = jsToStr(val)
				if v == "checkbox" or v == "radio" then el.kind = "check"; el.inputType = v else el.kind = "input"; el.inputType = v end
			end
		elseif key == "onclick" or key == "oninput" or key == "onchange" or key == "onsubmit" then
			local ev = key:sub(3)
			el.listeners[ev] = isFn(val) and { val } or {}
		else
			el.attrs[key] = jsToStr(val); markDirty(rt)
		end
	elseif kind == "style" then
		local el = obj.ref
		if key == "cssText" then
			el.style = {}
			for decl in jsToStr(val):gmatch("[^;]+") do local p, v = decl:match("^%s*([%w%-]+)%s*:%s*(.-)%s*$"); if p then el.style[propToCamel(p)] = v end end
		else
			el.style[key] = val
		end
		markDirty(rt)
	elseif kind == "document" then
		if key == "title" then rt.title = jsToStr(val); if rt.onTitle then rt.onTitle(rt.title) end end
	elseif kind == "location" then
		if key == "href" and rt.onNavigate then rt.onNavigate(jsToStr(val)) end
	elseif kind == "storage" then
		rt.storage[key] = jsToStr(val)
	else
		rawset(obj, key, val)
	end
end

local function normalizeKey(key)
	if type(key) == "number" then return key end
	return key
end

getMember = function(rt, obj, key)
	if obj == nil then jsError("Nao foi possivel ler propriedade '" .. tostring(key) .. "' de indefinido") end
	local ty = type(obj)
	if ty == "string" then
		if key == "length" then return #obj end
		local m = strMethod(rt, obj, key)
		if m then return m end
		return nil
	end
	if ty == "number" then
		if key == "toFixed" then return native(function(_, a) return string.format("%." .. math.max(0, math.min(10, toInt(a[1]))) .. "f", obj) end) end
		if key == "toString" then return native(function() return numToStr(obj) end) end
		return nil
	end
	if ty ~= "table" then return nil end
	if isArray(obj) then
		local k = key
		if type(k) == "string" and k:match("^%d+$") then k = tonumber(k) end
		if k == "length" then return obj.n end
		if type(k) == "number" then return obj[math.floor(k) + 1] end
		local m = arrayMethod(rt, obj, k)
		if m then return m end
		return nil
	end
	if isHost(obj) then return hostGet(rt, obj, key) end
	if isFn(obj) then
		if key == "call" then return native(function(_, a) local args = {}; for i = 2, #a do args[#args + 1] = a[i] end; return callValue(rt, obj, a[1], args) end) end
		if key == "apply" then return native(function(_, a) local args = {}; if isArray(a[2]) then for i = 1, a[2].n do args[i] = a[2][i] end end; return callValue(rt, obj, a[1], args) end) end
		return nil
	end
	local v = rawget(obj, key)
	return v
end

setMember = function(rt, obj, key, val)
	if obj == nil then jsError("Nao foi possivel definir propriedade '" .. tostring(key) .. "' de indefinido") end
	local ty = type(obj)
	if ty ~= "table" then return end
	if isArray(obj) then
		local k = key
		if type(k) == "string" and k:match("^%d+$") then k = tonumber(k) end
		if k == "length" then
			local newLen = math.max(0, toInt(val))
			for i = newLen + 1, obj.n do obj[i] = nil end
			obj.n = newLen
			return
		end
		if type(k) == "number" then
			local idx = math.floor(k) + 1
			obj[idx] = val
			if idx > obj.n then obj.n = idx end
			return
		end
		rawset(obj, key, val)
		return
	end
	if isHost(obj) then hostSet(rt, obj, key, val); return end
	rawset(obj, key, val)
end

-- Evaluation -------------------------------------------------------------------
local function makeRefForIdentifier(env, name)
	return {
		get = function() return envGet(env, name) end,
		set = function(v) envSet(env, name, v) end,
	}
end

getRef = function(rt, node, env)
	if node.type == "Identifier" then return makeRefForIdentifier(env, node.name) end
	if node.type == "Member" then
		local obj = evalExpr(rt, node.object, env)
		local key = node.computed and evalExpr(rt, node.property, env) or node.property.value
		return {
			get = function() return getMember(rt, obj, normalizeKey(key)) end,
			set = function(v) setMember(rt, obj, normalizeKey(key), v) end,
		}
	end
	jsError("alvo de atribuicao invalido")
end

local function applyBinary(op, a, b)
	if op == "+" then
		if type(a) == "string" or type(b) == "string" then return jsToStr(a) .. jsToStr(b) end
		return toNum(a) + toNum(b)
	elseif op == "-" then return toNum(a) - toNum(b)
	elseif op == "*" then return toNum(a) * toNum(b)
	elseif op == "/" then return toNum(a) / toNum(b)
	elseif op == "%" then return toNum(a) % toNum(b)
	elseif op == "**" then return toNum(a) ^ toNum(b)
	elseif op == "==" then return looseEq(a, b)
	elseif op == "!=" then return not looseEq(a, b)
	elseif op == "===" then return strictEq(a, b)
	elseif op == "!==" then return not strictEq(a, b)
	elseif op == "<" then
		if type(a) == "string" and type(b) == "string" then return a < b end
		return toNum(a) < toNum(b)
	elseif op == ">" then
		if type(a) == "string" and type(b) == "string" then return a > b end
		return toNum(a) > toNum(b)
	elseif op == "<=" then
		if type(a) == "string" and type(b) == "string" then return a <= b end
		return toNum(a) <= toNum(b)
	elseif op == ">=" then
		if type(a) == "string" and type(b) == "string" then return a >= b end
		return toNum(a) >= toNum(b)
	end
	return nil
end

evalExpr = function(rt, node, env)
	rt.steps += 1
	if rt.steps > rt.maxSteps then jsError("limite de execucao atingido (possivel loop infinito)") end
	local ty = node.type
	if ty == "Literal" then
		if node.nilValue then return nil end
		return node.value
	elseif ty == "Template" then
		local out = {}
		for _, p in ipairs(node.parts) do
			if p.expr then out[#out + 1] = jsToStr(evalExpr(rt, p.expr, env)) else out[#out + 1] = p.text or "" end
		end
		return table.concat(out)
	elseif ty == "Identifier" then
		if node.name == "undefined" then return nil end
		if node.name == "NaN" then return 0 / 0 end
		return envGet(env, node.name)
	elseif ty == "ArrayLiteral" then
		local items = {}
		for i, elx in ipairs(node.elements) do items[i] = evalExpr(rt, elx, env) end
		return newArray(items)
	elseif ty == "ObjectLiteral" then
		local obj = {}
		for _, pr in ipairs(node.props) do rawset(obj, pr.key, evalExpr(rt, pr.value, env)) end
		return obj
	elseif ty == "FunctionExpr" then
		if node.name and node.name ~= "" then
			local f = makeUserFn(node, env, node.name)
			envDeclare(env, node.name, f)
			return f
		end
		return makeUserFn(node, env)
	elseif ty == "Unary" then
		local op = node.op
		if op == "typeof" then
			if node.argument.type == "Identifier" and envGet(env, node.argument.name) == nil then return "undefined" end
			return jsTypeof(evalExpr(rt, node.argument, env))
		end
		local v = evalExpr(rt, node.argument, env)
		if op == "!" then return not truthy(v)
		elseif op == "-" then return -toNum(v)
		elseif op == "+" then return toNum(v)
		elseif op == "~" then return -1 - toInt(v)
		elseif op == "void" then return nil end
		return nil
	elseif ty == "Update" then
		local ref = getRef(rt, node.target, env)
		local old = toNum(ref.get())
		local new = node.op == "++" and (old + 1) or (old - 1)
		ref.set(new)
		return node.prefix and new or old
	elseif ty == "Binary" then
		local op = node.op
		if op == "&&" then
			local l = evalExpr(rt, node.left, env); if not truthy(l) then return l end; return evalExpr(rt, node.right, env)
		elseif op == "||" then
			local l = evalExpr(rt, node.left, env); if truthy(l) then return l end; return evalExpr(rt, node.right, env)
		end
		local a = evalExpr(rt, node.left, env)
		local b = evalExpr(rt, node.right, env)
		return applyBinary(op, a, b)
	elseif ty == "Conditional" then
		if truthy(evalExpr(rt, node.test, env)) then return evalExpr(rt, node.consequent, env) end
		return evalExpr(rt, node.alternate, env)
	elseif ty == "Assign" then
		local ref = getRef(rt, node.target, env)
		local val
		if node.op == "=" then val = evalExpr(rt, node.value, env)
		else
			local cur = ref.get()
			local rhs = evalExpr(rt, node.value, env)
			val = applyBinary(node.op:sub(1, 1), cur, rhs)
		end
		ref.set(val)
		return val
	elseif ty == "Member" then
		local obj = evalExpr(rt, node.object, env)
		local key = node.computed and evalExpr(rt, node.property, env) or node.property.value
		return getMember(rt, obj, normalizeKey(key))
	elseif ty == "Call" then
		local calleeNode = node.callee
		local thisVal = nil
		local fn
		if calleeNode.type == "Member" then
			thisVal = evalExpr(rt, calleeNode.object, env)
			local key = calleeNode.computed and evalExpr(rt, calleeNode.property, env) or calleeNode.property.value
			fn = getMember(rt, thisVal, normalizeKey(key))
		else
			fn = evalExpr(rt, calleeNode, env)
		end
		local args = {}
		for i, a in ipairs(node.args) do args[i] = evalExpr(rt, a, env) end
		if fn == nil then jsError("tentativa de chamar algo que nao e funcao") end
		return callValue(rt, fn, thisVal, args)
	elseif ty == "New" then
		if node.callee.type == "Identifier" and node.callee.name == "Array" then
			local args = {}
			for i, a in ipairs(node.args) do args[i] = evalExpr(rt, a, env) end
			if #args == 1 and type(args[1]) == "number" then return newArray() end
			return newArray(args)
		end
		if node.callee.type == "Identifier" and node.callee.name == "Object" then return {} end
		local args = {}
		for i, a in ipairs(node.args) do args[i] = evalExpr(rt, a, env) end
		local fn = evalExpr(rt, node.callee, env)
		if isFn(fn) then return callValue(rt, fn, nil, args) end
		jsError("construtor nao suportado")
	end
	jsError("expressao nao suportada: " .. tostring(ty))
end

-- Statements -------------------------------------------------------------------
local function hoistFunctions(body, env, rt)
	for _, st in ipairs(body or {}) do
		if st.type == "FunctionDecl" then
			envDeclare(env, st.name, makeUserFn({ params = st.params, body = st.body }, env, st.name))
		end
	end
end

local function execBlock(rt, body, env, isFunctionBody, thisVal)
	if not isFunctionBody then env = newEnv(env) end
	hoistFunctions(body, env, rt)
	for _, st in ipairs(body or {}) do
		if st.type ~= "FunctionDecl" then
			local sig = execStmt(rt, st, env)
			if sig then return sig end
		end
	end
	return nil
end

execStmt = function(rt, st, env)
	rt.steps += 1
	if rt.steps > rt.maxSteps then jsError("limite de execucao atingido (possivel loop infinito)") end
	local ty = st.type
	if ty == "Empty" or ty == "FunctionDecl" then return nil end
	if ty == "Block" then return execBlock(rt, st.body, env, false) end
	if ty == "VarDecl" then
		for _, d in ipairs(st.decls) do
			local val = nil
			if d.init then val = evalExpr(rt, d.init, env) end
			envDeclare(env, d.name, val)
		end
		return nil
	end
	if ty == "ExprStmt" then evalExpr(rt, st.expression, env); return nil end
	if ty == "If" then
		if truthy(evalExpr(rt, st.test, env)) then return execStmt(rt, st.consequent, env)
		elseif st.alternate then return execStmt(rt, st.alternate, env) end
		return nil
	end
	if ty == "While" then
		local guard = 0
		while truthy(evalExpr(rt, st.test, env)) do
			guard += 1; if guard > 200000 then jsError("loop muito longo") end
			local sig = execStmt(rt, st.body, env)
			if sig then
				if sig.type == "break" then break end
				if sig.type == "return" then return sig end
			end
		end
		return nil
	end
	if ty == "DoWhile" then
		local guard = 0
		repeat
			guard += 1; if guard > 200000 then jsError("loop muito longo") end
			local sig = execStmt(rt, st.body, env)
			if sig then
				if sig.type == "break" then break end
				if sig.type == "return" then return sig end
			end
		until not truthy(evalExpr(rt, st.test, env))
		return nil
	end
	if ty == "For" then
		local loopEnv = newEnv(env)
		if st.init then
			if st.init.type == "VarDecl" then execStmt(rt, st.init, loopEnv) else execStmt(rt, st.init, loopEnv) end
		end
		local guard = 0
		while true do
			if st.test and not truthy(evalExpr(rt, st.test, loopEnv)) then break end
			guard += 1; if guard > 200000 then jsError("loop muito longo") end
			local sig = execStmt(rt, st.body, loopEnv)
			if sig then
				if sig.type == "break" then break end
				if sig.type == "return" then return sig end
			end
			if st.update then evalExpr(rt, st.update, loopEnv) end
		end
		return nil
	end
	if ty == "Return" then
		local val = nil
		if st.argument then val = evalExpr(rt, st.argument, env) end
		return { type = "return", value = val }
	end
	if ty == "Break" then return { type = "break" } end
	if ty == "Continue" then return { type = "continue" } end
	if ty == "Throw" then
		local v = evalExpr(rt, st.argument, env)
		error({ __jserr = true, message = "throw: " .. jsDisplay(v) }, 0)
	end
	if ty == "Try" then
		local ok, res = pcall(function() return execBlockPayload(rt, st.block.body, env) end)
		if not ok then
			if type(res) == "table" and res.__jserr and st.handler then
				local catchEnv = newEnv(env)
				if st.handler.param then envDeclare(catchEnv, st.handler.param, res.message) end
				local sig = execBlock(rt, st.handler.body, catchEnv, true)
				if sig then return sig end
			elseif type(res) == "table" and (res.__jserr or res.__parse) then
				-- rethrow JS errors that have no handler
				if not st.handler then error(res, 0) end
			else error(res, 0) end
		else
			if res then return res end
		end
		if st.finalizer then return execBlock(rt, st.finalizer.body, env, true) end
		return nil
	end
	jsError("comando nao suportado: " .. tostring(ty))
end

function execBlockPayload(rt, body, env)
	return execBlock(rt, body, env, true)
end

callValue = function(rt, fn, thisVal, args)
	if not isFn(fn) then jsError("valor nao e uma funcao") end
	if fn.native then return fn.native(thisVal, args or {}, rt) end
	local fenv = newEnv(fn.env)
	fenv.vars["this"] = thisVal
	fenv.vars["arguments"] = newArray(args or {})
	for i, pname in ipairs(fn.params or {}) do fenv.vars[pname] = (args or {})[i] end
	if fn.name and fn.name ~= "" then fenv.vars[fn.name] = fn end
	rt.steps += 1
	if fn.exprBody then
		local env2 = newEnv(fenv)
		hoistFunctions({}, env2, rt)
		return evalExpr(rt, fn.body, env2)
	end
	local body = fn.body and fn.body.body or {}
	hoistFunctions(body, fenv, rt)
	for _, st in ipairs(body) do
		if st.type ~= "FunctionDecl" then
			local sig = execStmt(rt, st, fenv)
			if sig and sig.type == "return" then return sig.value end
		end
	end
	return nil
end

-- Runtime methods ---------------------------------------------------------------
function Runtime:log(level, args)
	local parts = {}
	for i = 1, #args do parts[i] = jsDisplay(args[i], 0) end
	local msg = table.concat(parts, " ")
	if self.onLog then self.onLog(level, msg) end
end

function Runtime:schedule(fn, ms, isInterval, timerId)
	local delay = math.max(0, math.min(600000, tonumber(ms) or 0)) / 1000
	local entry = { cancelled = false, isInterval = isInterval }
	self.timers[timerId] = entry
	local function runOnce()
		if not self.alive or entry.cancelled or not isFn(fn) then return end
		self.steps = 0
		local ok, err = pcall(function() callValue(self, fn, nil, {}) end)
		if not ok then self:log("error", { "Erro em timer: " .. self:formatError(err) }) end
		if self.dirty and self.onDirty then self.onDirty() end
	end
	if isInterval then
		task.spawn(function()
			while self.alive and not entry.cancelled do
				task.wait(math.max(0.03, delay))
				if not self.alive or entry.cancelled then break end
				runOnce()
			end
		end)
	else
		task.delay(delay, runOnce)
	end
	return timerId
end

function Runtime:formatError(err)
	if type(err) == "table" then return tostring(err.message or "erro") end
	return tostring(err)
end

local function buildGlobals(rt)
	local genv = newEnv(nil)
	rt.genv = genv

	rt.consoleHost = { __host = "console" }
	rt.documentHost = { __host = "document" }
	rt.storageHost = { __host = "storage" }
	rt.locationHost = { __host = "location" }
	rt.windowHost = { __host = "window" }
	genv.vars["console"] = rt.consoleHost
	genv.vars["document"] = rt.documentHost
	genv.vars["window"] = rt.windowHost
	genv.vars["globalThis"] = rt.windowHost
	genv.vars["localStorage"] = rt.storageHost
	genv.vars["sessionStorage"] = rt.storageHost
	genv.vars["location"] = rt.locationHost

	rt.setTimeoutFn = native(function(_, a) rt.nextTimer += 1; local id = rt.nextTimer; rt:schedule(a[1], a[2] or 0, false, id); return id end)
	rt.clearTimeoutFn = native(function(_, a) local e = rt.timers[tonumber(a[1]) or 0]; if e then e.cancelled = true end end)
	rt.setIntervalFn = native(function(_, a) rt.nextTimer += 1; local id = rt.nextTimer; rt:schedule(a[1], a[2] or 100, true, id); return id end)
	rt.clearIntervalFn = rt.clearTimeoutFn
	rt.alertFn = native(function(_, a) local m = jsDisplay(a[1]); if rt.onAlert then rt.onAlert(m) end; rt:log("log", { "[alert] " .. m }) end)
	genv.vars["setTimeout"] = rt.setTimeoutFn
	genv.vars["clearTimeout"] = rt.clearTimeoutFn
	genv.vars["setInterval"] = rt.setIntervalFn
	genv.vars["clearInterval"] = rt.clearIntervalFn
	genv.vars["alert"] = rt.alertFn
	genv.vars["confirm"] = native(function(_, a) if rt.onAlert then rt.onAlert("[confirm] " .. jsDisplay(a[1])) end; return true end)
	genv.vars["prompt"] = native(function(_, a) return "" end)

	genv.vars["parseInt"] = native(function(_, a)
		local s = jsToStr(a[1]):match("^%s*(%-?%d+)")
		local n = tonumber(s)
		if not n and a[1] ~= nil then local t = type(a[1]); if t == "number" then return math.floor(a[1]) elseif t == "string" then n = tonumber(a[1]:match("^%s*(%-?[%d%.]+)")) end end
		return n and math.floor(n) or 0 / 0
	end)
	genv.vars["parseFloat"] = native(function(_, a) local n = tonumber(jsToStr(a[1]):match("^%s*(%-?[%d%.]+)")); return n or 0 / 0 end)
	genv.vars["isNaN"] = native(function(_, a) local v = tonumber(a[1]); return v == nil end)
	genv.vars["String"] = native(function(_, a) if a[1] == nil then return "" end; return jsToStr(a[1]) end)
	genv.vars["Number"] = native(function(_, a) if a[1] == nil then return 0 end; return toNum(a[1]) end)
	genv.vars["Boolean"] = native(function(_, a) return truthy(a[1]) end)
	genv.vars["isFinite"] = native(function(_, a) local v = tonumber(a[1]); return v ~= nil and v == v and v ~= math.huge and v ~= -math.huge end)

	local mathObj = {}
	mathObj.PI = math.pi; mathObj.E = math.exp(1); mathObj.LN2 = math.log(2); mathObj.SQRT2 = math.sqrt(2)
	mathObj.floor = native(function(_, a) return math.floor(toNum(a[1])) end)
	mathObj.ceil = native(function(_, a) return math.ceil(toNum(a[1])) end)
	mathObj.round = native(function(_, a) return math.floor(toNum(a[1]) + 0.5) end)
	mathObj.abs = native(function(_, a) return math.abs(toNum(a[1])) end)
	mathObj.min = native(function(_, a) local m = toNum(a[1]); for i = 2, #a do if toNum(a[i]) < m then m = toNum(a[i]) end end; return m end)
	mathObj.max = native(function(_, a) local m = toNum(a[1]); for i = 2, #a do if toNum(a[i]) > m then m = toNum(a[i]) end end; return m end)
	mathObj.pow = native(function(_, a) return toNum(a[1]) ^ toNum(a[2]) end)
	mathObj.sqrt = native(function(_, a) return math.sqrt(toNum(a[1])) end)
	mathObj.random = native(function(_, a)
		if #a == 0 then return math.random() end
		if #a == 1 then return math.random(1, math.max(1, toInt(a[1]))) end
		return math.random(toInt(a[1]), toInt(a[2]))
	end)
	mathObj.sin = native(function(_, a) return math.sin(toNum(a[1])) end)
	mathObj.cos = native(function(_, a) return math.cos(toNum(a[1])) end)
	mathObj.trunc = native(function(_, a) return toInt(a[1]) end)
	genv.vars["Math"] = mathObj
	genv.vars["JSON"] = { __host = "json" }

	local arrayObj = {}
	arrayObj.isArray = native(function(_, a) return isArray(a[1]) end)
	arrayObj.from = native(function(_, a) local src = a[1]; if isArray(src) then local out = {}; for i = 1, src.n do out[i] = src[i] end; return newArray(out) end; return newArray() end)
	genv.vars["Array"] = arrayObj

	local objectObj = {}
	objectObj.keys = native(function(_, a) local o = a[1]; local out = {}; if type(o) == "table" and not isArray(o) and not isHost(o) then for k, v in pairs(o) do if not tostring(k):match("^__") then out[#out + 1] = tostring(k) end end end; return newArray(out) end)
	objectObj.values = native(function(_, a) local o = a[1]; local out = {}; if type(o) == "table" and not isArray(o) and not isHost(o) then for k, v in pairs(o) do if not tostring(k):match("^__") then out[#out + 1] = v end end end; return newArray(out) end)
	objectObj.assign = native(function(_, a) local target = a[1]; if type(target) ~= "table" then target = {} end; for i = 2, #a do local src = a[i]; if type(src) == "table" then for k, v in pairs(src) do if not tostring(k):match("^__") then target[k] = v end end end end; return target end)
	genv.vars["Object"] = objectObj
end

function Runtime:runScripts(scripts)
	if self.destroyed then return end
	for idx, s in ipairs(scripts or {}) do
		local code = s.code or ""
		if code ~= "" then
			self.steps = 0
			local ok, err = pcall(function()
				local parser = newParser(code)
				local ast = parser:parseProgram()
				execBlock(self, ast.body, self.genv, true)
			end)
			if not ok then
				self:log("error", { "JS erro (script " .. idx .. "): " .. self:formatError(err) })
			end
		end
	end
	-- DOMContentLoaded + load listeners
	if not self.booted then
		self.booted = true
		for _, list in ipairs({ self.domReadyListeners, self.loadListeners }) do
			for _, cb in ipairs(list) do
				self.steps = 0
				local ok, err = pcall(function() callValue(self, cb, nil, {}) end)
				if not ok then self:log("error", { "JS erro (evento): " .. self:formatError(err) }) end
			end
		end
	end
	if self.dirty and self.onDirty then self.onDirty() end
end

function Runtime:dispatch(el, evType, extra)
	if self.destroyed or not el then return false end
	local list = el.listeners and el.listeners[evType]
	if not list or #list == 0 then return false end
	local ev = { type = evType, target = elementHost(el), currentTarget = elementHost(el), defaultPrevented = false, propagationStopped = false }
	ev.preventDefault = native(function() ev.defaultPrevented = true end)
	ev.stopPropagation = native(function() ev.propagationStopped = true end)
	if extra then for k, v in pairs(extra) do ev[k] = v end end
	-- copy list: listeners may mutate it
	local snapshot = {}
	for i, f in ipairs(list) do snapshot[i] = f end
	for _, cb in ipairs(snapshot) do
		self.steps = 0
		local ok, err = pcall(function() callValue(self, cb, ev.currentTarget, { ev }) end)
		if not ok then self:log("error", { "JS erro (" .. evType .. "): " .. self:formatError(err) }) end
	end
	return ev.defaultPrevented == true
end

function Runtime:consumeDirty()
	if self.dirty then self.dirty = false; return true end
	return false
end

function Runtime:destroy()
	self.destroyed = true
	self.alive = false
	for _, e in pairs(self.timers) do e.cancelled = true end
	self.timers = {}
end

function TinyJS.new(opts)
	local rt = setmetatable({
		root = opts.domRoot, url = opts.url or "", title = opts.title or "",
		onLog = opts.onLog, onTitle = opts.onTitle, onDirty = opts.onDirty, onAlert = opts.onAlert, onNavigate = opts.onNavigate,
		dirty = false, alive = true, destroyed = false, steps = 0, maxSteps = 300000,
		timers = {}, nextTimer = 0, storage = {}, domReadyListeners = {}, loadListeners = {}, booted = false,
	}, Runtime)
	buildGlobals(rt)
	return rt
end

TinyJS.parseOnly = function(code)
	local ast = newParser(code):parseProgram()
	return ast
end

return TinyJS
