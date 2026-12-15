// Fuzz CET's lsqlite3 binding (src/lsqlite3/lsqlite3.cpp + authorizer.h): the `sqlite3` module that mod
// Lua scripts use. Each input is SQL text a mod could pass to the API; a fresh Lua state and an in-memory
// database are created per input, so no state survives between inputs.
#include <cstddef>
#include <cstdint>

#include <lua.hpp>

#include "lsqlite3/lsqlite3.h"

static const char* kDriver = R"LUA(
local sql = ...
sqlite3.complete(sql)
local db = sqlite3.open_memory()
-- Callbacks a mod can register; the fuzzed SQL reaches them through f(), agg() and COLLATE c.
db:create_function("f", -1, function(ctx, ...)
  local a = ...
  local t = type(a)
  if t == "number" then ctx:result_number(a) ctx:result_int(math.floor(a)) ctx:result_double(a)
  elseif t == "string" then ctx:result_text(a) ctx:result_blob(a)
  elseif select("#", ...) > 2 then ctx:result_error("too many")
  else ctx:result_null() end
  ctx:result(a)
  ctx:user_data()
end)
db:create_aggregate("agg", -1, function(ctx, ...)
  local d = ctx:get_aggregate_data() or 0
  ctx:set_aggregate_data(d + select("#", ...))
  ctx:aggregate_count()
end, function(ctx) ctx:result(ctx:get_aggregate_data()) end)
db:create_collation("c", function(a, b) if a == b then return 0 elseif a < b then return -1 else return 1 end end)
db:update_hook(function(ud, op, dbn, tbl, rowid) end)
db:commit_hook(function() return false end)
db:rollback_hook(function() end)
db:trace(function(ud, s) end)
db:exec("CREATE TABLE t(a,b,c); INSERT INTO t VALUES(1,'x',x'00ff'); INSERT INTO t VALUES(2.5,NULL,'y');")
pcall(function() db:exec(sql, function(ud, n, vals, names) return 0 end) end)
pcall(function() for a in db:nrows(sql) do end end)
pcall(function() for a, b in db:urows(sql) do end end)
pcall(function() for r in db:rows(sql) do end end)
pcall(function()
  local st = db:prepare(sql)
  if not st then return end
  local n = st:bind_parameter_count()
  local pool = {1, "a", 2.5, nil, "x'00'", -7, true}
  for i = 1, n do pcall(function() st:bind(i, pool[(i - 1) % #pool + 1]) end) end
  pcall(function() st:bind_blob(1, "\0\1\2") end)
  local named = {}
  for i = 1, n do
    local name = st:bind_parameter_name(i)
    if name then named[name:sub(2)] = i end
  end
  pcall(function() st:bind_names(named) end)
  pcall(function() for row in st:nrows() do end end)
  st:reset()
  pcall(function() for row in st:rows() do end end)
  st:reset()
  pcall(function()
    while st:step() == sqlite3.ROW do
      local c = st:columns()
      st:get_values() st:get_names() st:get_types() st:get_uvalues() st:get_unames() st:get_utypes()
      st:get_named_values() st:get_named_types()
      for i = 0, c - 1 do st:get_value(i) st:get_name(i) st:get_type(i) end
    end
  end)
  st:last_insert_rowid()
  st:finalize()
end)
pcall(function()
  local db2 = sqlite3.open_memory()
  local bk = sqlite3.backup_init(db2, "main", db, "main")
  if bk then bk:step(-1) bk:remaining() bk:pagecount() bk:finish() end
  db2:close()
end)
pcall(function() db:errcode() db:errmsg() db:changes() db:total_changes() db:last_insert_rowid() db:db_filename("main") end)
db:close()
)LUA";

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
    lua_State* L = luaL_newstate();
    if (L == nullptr)
        return 0;
    luaL_openlibs(L);
    lua_pushcfunction(L, luaopen_lsqlite3);
    if (lua_pcall(L, 0, 1, 0) == 0)
    {
        lua_setglobal(L, "sqlite3");
        if (luaL_loadstring(L, kDriver) == 0)
        {
            lua_pushlstring(L, reinterpret_cast<const char*>(data), size);
            lua_pcall(L, 1, 0, 0);
        }
    }
    lua_close(L);
    return 0;
}
