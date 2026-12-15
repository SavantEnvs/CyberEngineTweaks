// Known-answer checks for the two fuzzed units, built with normal flags and run by mayhem/test.sh.
// Prints one "ok <name>" / "not ok <name>" line per check; test.sh requires every named check to say "ok".
#include <cstdio>
#include <string>
#include <string_view>

#include <lua.hpp>

#include "common/TextProcessor.h"
#include "lsqlite3/lsqlite3.h"

#ifndef SALAM_HEX
#define SALAM_HEX "efbba1efbbbcefbab3"
#endif

static void report(const char* name, bool ok) { std::printf("%s %s\n", ok ? "ok" : "not ok", name); }

static std::string hex(const std::string& s)
{
    static const char* d = "0123456789abcdef";
    std::string h;
    for (unsigned char c : s) { h += d[c >> 4]; h += d[c & 15]; }
    return h;
}

static void text_checks()
{
    std::string out = "untouched";
    report("text_ascii_unchanged", !TextProcessor::Process("hello world", out) && out == "untouched");
    report("text_ascii_copy", TextProcessor::Process(std::string_view("abc##id")) == "abc##id");

    // U+0633 U+0644 U+0627 U+0645 ("salam"): shaped into presentation forms and reordered RTL.
    const std::string salam = "\xd8\xb3\xd9\x84\xd8\xa7\xd9\x85";
    const bool changed = TextProcessor::Process(salam, out);
    std::printf("# salam -> %s\n", hex(out).c_str());
    report("text_arabic_shaped", changed && hex(out) == SALAM_HEX);

    // The ImGui "##id" suffix is kept verbatim after the shaped visible part.
    const std::string withId = salam + "##id";
    const std::string r = TextProcessor::Process(withId);
    std::printf("# salam##id -> %s\n", hex(r).c_str());
    report("text_imgui_id_kept", r.size() > 4 && r.substr(r.size() - 4) == "##id" && hex(r.substr(0, r.size() - 4)) == SALAM_HEX);
}

static const char* kSql = R"LUA(
local db = sqlite3.open_memory()
local res = {}
db:exec("CREATE TABLE t(a,b); INSERT INTO t VALUES(1,'x'); INSERT INTO t VALUES(2,'y');")
local sum = 0
for a, b in db:urows("SELECT a, b FROM t") do sum = sum + a end
res.sum = sum
local st = db:prepare("SELECT ? + ?, :n || 'z'")
st:bind_values(40, 2, "q")
for x, y in st:urows() do res.bind = tostring(x) .. "," .. y end
st:finalize()
res.attach = db:exec("ATTACH DATABASE 'evil.db' AS e")
res.attach_mem = db:exec("ATTACH DATABASE ':memory:' AS m")
res.pragma = db:exec("PRAGMA temp_store_directory = '/tmp'")
res.loadext = db:exec("SELECT load_extension('x')")
res.loadext_msg = db:errmsg()
db:close()
return string.format("sum=%d bind=%s attach=%d attach_mem=%d pragma=%d loadext=%d (%s)",
  res.sum, res.bind, res.attach, res.attach_mem, res.pragma, res.loadext, res.loadext_msg)
)LUA";

static void sql_checks()
{
    lua_State* L = luaL_newstate();
    luaL_openlibs(L);
    lua_pushcfunction(L, luaopen_lsqlite3);
    lua_pcall(L, 0, 1, 0);
    lua_setglobal(L, "sqlite3");
    std::string got = "<error>";
    if (luaL_loadstring(L, kSql) == 0 && lua_pcall(L, 0, 1, 0) == 0 && lua_isstring(L, -1))
        got = lua_tostring(L, -1);
    else if (lua_isstring(L, -1))
        got = std::string("<error> ") + lua_tostring(L, -1);
    std::printf("# sql -> %s\n", got.c_str());
    // SQLITE_AUTH == 23: the authorizer must refuse file ATTACH and store-directory pragmas; a denied function
    // fails with SQLITE_ERROR and sqlite's "not authorized to use function" message.
    report("sql_rows", got.find("sum=3 ") != std::string::npos);
    report("sql_bind", got.find("bind=42,qz ") != std::string::npos);
    report("sql_auth_attach_denied", got.find("attach=23 ") != std::string::npos);
    report("sql_auth_attach_memory_allowed", got.find("attach_mem=0 ") != std::string::npos);
    report("sql_auth_pragma_denied", got.find("pragma=23 ") != std::string::npos);
    report("sql_auth_load_extension_denied", got.find("loadext=1 (not authorized to use function: load_extension)") != std::string::npos);
    lua_close(L);
}

int main()
{
    text_checks();
    sql_checks();
    return 0;
}
