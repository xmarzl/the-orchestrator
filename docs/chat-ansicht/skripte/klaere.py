#!/usr/bin/env python3 -I
"""P0b Protokoll-Klaerung: claude -p stream-json gegen echtes claude.
Aufruf: python3 -I klaere.py <szenario>
Szenarien: q1_kontrolle, q1_session, q1_local, q2_mcp, q3_rewind, q3_ctl, q5_hooks, q5_mods_q6
Umgebung: CLAUDE_TESTDIR = cwd aller Laeufe (fester Testordner, Standard ~/.claude/jobs/chat-ansicht-tests),
MITSCHNITT_DIR = Ablage der Mitschnitte (Standard $TMPDIR/chat-ansicht-mitschnitte, nie im Repo).
Mitschnitte: $MITSCHNITT_DIR/<name>.ndjson, je Zeile {"dir":"in|out|err","t":sek,"msg":...};
erste in-Zeile argv und cwd, letzte {"_exit":n}. Session-IDs: $MITSCHNITT_DIR/sessions.txt.
Alle Laeufe mit --strict-mcp-config: keine MCP-Server des Nutzers. Exit 0 = Erwartung erfuellt."""
import json, os, queue, subprocess, sys, tempfile, threading, time

HIER = os.path.dirname(os.path.abspath(__file__))
TESTDATEN = os.path.normpath(os.path.join(HIER, "..", "testdaten"))  # Hilfsdateien im Repo
DATEN = os.environ.get("MITSCHNITT_DIR") or os.path.join(tempfile.gettempdir(), "chat-ansicht-mitschnitte")
CWD = os.environ.get("CLAUDE_TESTDIR") or os.path.expanduser("~/.claude/jobs/chat-ansicht-tests")
BASIS = ["claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json",
         "--verbose", "--model", "haiku", "--strict-mcp-config"]
PROJ = BASIS + ["--setting-sources", "project"]
FRAGE = ["--permission-mode", "default", "--permission-prompt-tool", "stdio"]
BEFEHL = 'python3 -c "print(6*7)"'
PROMPT = f"Run exactly this Bash command and nothing else: {BEFEHL} . Then tell me the output in one short sentence."
NOCHMAL = f"Run exactly the same Bash command again: {BEFEHL} . Then tell me the output in one short sentence."


def user(text, uuid=None):
    m = {"type": "user", "message": {"role": "user", "content": text}}
    if uuid: m["uuid"] = uuid
    return m


class Lauf:
    def __init__(self, name, args, env=None):
        self.name, self.q, self.events, self.t0 = name, queue.Queue(), [], time.time()
        self.f = open(os.path.join(DATEN, name + ".ndjson"), "w")
        self.p = subprocess.Popen(args, cwd=CWD, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True, env={**os.environ, **(env or {})})
        self.log("in", {"_argv": args, "_cwd": CWD, "_env": env or {}})
        for s, d in ((self.p.stdout, "out"), (self.p.stderr, "err")):
            threading.Thread(target=self._lies, args=(s, d), daemon=True).start()

    def log(self, d, msg):
        self.f.write(json.dumps({"dir": d, "t": round(time.time() - self.t0, 2), "msg": msg}, ensure_ascii=False) + "\n")
        self.f.flush()

    def _lies(self, s, d):
        for zeile in s:
            zeile = zeile.rstrip("\n")
            try: m = json.loads(zeile)
            except ValueError: m = zeile
            if d == "out": self.q.put(m)
            self.log(d, m)

    def send(self, m):
        self.log("in", m); self.p.stdin.write(json.dumps(m) + "\n"); self.p.stdin.flush()

    def warte(self, pred, timeout=90):
        ende = time.time() + timeout
        while time.time() < ende:
            try: m = self.q.get(timeout=1)
            except queue.Empty:
                if self.p.poll() is not None: return None
                continue
            self.events.append(m)
            if isinstance(m, dict) and pred(m): return m
        return None

    def ende(self, timeout=20):
        try: self.p.stdin.close()
        except OSError: pass
        try: self.p.wait(timeout)
        except subprocess.TimeoutExpired: self.p.kill(); self.p.wait()
        self.log("in", {"_exit": self.p.returncode}); self.f.close()
        sid = self.sid()
        if sid:
            with open(os.path.join(DATEN, "sessions.txt"), "a") as f: f.write(f"{sid} {self.name}\n")
        return self.p.returncode

    def sid(self):
        for m in self.events:
            if isinstance(m, dict) and m.get("session_id"): return m["session_id"]

    def alle(self, typ, sub=None):
        return [m for m in self.events if isinstance(m, dict) and m.get("type") == typ
                and (sub is None or m.get("subtype") == sub)]


ist_result = lambda m: m.get("type") == "result"
ist_frage = lambda m: m.get("type") == "control_request" and m["request"].get("subtype") == "can_use_tool"
frage_oder_result = lambda m: ist_frage(m) or ist_result(m)


def erlauben(r, cr, updated=None):
    body = {"behavior": "allow", "updatedInput": cr["request"]["input"]}
    if updated is not None: body["updatedPermissions"] = updated
    r.send({"type": "control_response", "response": {"subtype": "success", "request_id": cr["request_id"], "response": body}})


def ablehnen(r, cr):
    r.send({"type": "control_response", "response": {"subtype": "success", "request_id": cr["request_id"],
                                                     "response": {"behavior": "deny", "message": "zweite Frage abgelehnt"}}})


def texte(r):
    return [b.get("text", "") for m in r.alle("assistant") for b in m["message"]["content"] if b.get("type") == "text"]


def ja_immer(name, ziel, quellen="project"):
    """Erste Frage mit allow + updatedPermissions (aus permission_suggestions, Ziel ersetzt) beantworten,
    dann denselben Befehl erneut anfordern. ziel=None: Kontrolle ohne updatedPermissions."""
    r = Lauf(name, BASIS + ["--setting-sources", quellen] + FRAGE + ["--replay-user-messages"])
    r.send(user(PROMPT))
    cr = r.warte(frage_oder_result)
    if not (cr and ist_frage(cr)):
        print(name, "keine erste Frage"); r.ende(); return 1
    upd = None
    if ziel:
        upd = [dict(s, destination=ziel) for s in cr["request"].get("permission_suggestions", [])]
    erlauben(r, cr, upd)
    r.warte(ist_result)
    r.send(user(NOCHMAL))
    zweite = r.warte(frage_oder_result)
    gefragt = bool(zweite and ist_frage(zweite))
    if gefragt:
        ablehnen(r, zweite); r.warte(ist_result)
    code = r.ende()
    print(name, "updatedPermissions:", json.dumps(upd), "zweite Frage:", gefragt, "exit", code, "sid", r.sid())
    if ziel is None: return 0 if gefragt else 1
    return 1 if gefragt else 0


def q1_local():
    """Ziel localSettings: schreibt claude die Regel in .claude/settings.local.json des cwd,
    und fragt ein neuer Prozess (setting-sources project,local) dann nicht mehr?"""
    pfad = os.path.join(CWD, ".claude", "settings.local.json")
    if os.path.exists(pfad): print("abbruch:", pfad, "existiert schon"); return 2
    # Erster Lauf (q1_local_a, Ergebnis im Bericht) lief mit setting-sources project: Regel in Datei,
    # zweite Frage kam trotzdem. Daher hier project,local, damit die Regel sofort greifen kann.
    a = ja_immer("q1_local_a2", "localSettings", "project,local")
    inhalt = open(pfad).read() if os.path.exists(pfad) else None
    print("settings.local.json nach Lauf a:", inhalt)
    with open(os.path.join(DATEN, "q1_local_settings.json"), "w") as f: f.write(inhalt or "(fehlt)\n")
    r = Lauf("q1_local_b", BASIS + ["--setting-sources", "project,local"] + FRAGE)
    r.send(user(PROMPT))
    m = r.warte(frage_oder_result)
    gefragt = bool(m and ist_frage(m))
    if gefragt: ablehnen(r, m)
    r.warte(ist_result) if not (m and ist_result(m)) else None
    code = r.ende()
    meta = [x for u in r.alle("user") for x in (u.get("tool_result_meta") or [])]
    print("neuer Prozess fragt:", gefragt, "meta:", json.dumps(meta), "exit", code, "sid", r.sid())
    # Aufraeumen: nur die eigene Testdatei, der Ordner bleibt.
    if os.path.exists(pfad):
        os.remove(pfad)
        try: os.rmdir(os.path.dirname(pfad))
        except OSError: pass
    return 0 if (a == 0 and inhalt and not gefragt) else 1


def q2_mcp():
    cfg = {"mcpServers": {"pruef": {"type": "stdio", "command": "python3",
                                    "args": ["-I", os.path.join(TESTDATEN, "mcp_test_server.py")]}}}
    r = Lauf("q2_mcp", PROJ + FRAGE + ["--mcp-config", json.dumps(cfg)])
    r.send(user("Call the MCP tool mcp__pruef__addiere with a=2 and b=3. Then tell me its exact output."))
    cr = r.warte(frage_oder_result, 120)
    gefragt = bool(cr and ist_frage(cr))
    if gefragt: erlauben(r, cr); r.warte(ist_result)
    code = r.ende()
    init = (r.alle("system", "init") or [{}])[0]
    uses = [b["name"] for m in r.alle("assistant") for b in m["message"]["content"] if b.get("type") == "tool_use"]
    print("mcp_servers:", init.get("mcp_servers"), "mcp-tools:", [t for t in init.get("tools", []) if t.startswith("mcp__")])
    print("tool_use:", uses, "can_use_tool:", gefragt, cr["request"]["tool_name"] if gefragt else None)
    print("texte:", texte(r)[-1:], "exit", code, "sid", r.sid())
    return 0 if gefragt and cr["request"]["tool_name"] == "mcp__pruef__addiere" else 1


def q3_rewind():
    a = Lauf("q3_rewind_a", PROJ + ["--replay-user-messages"])
    a.send(user("Remember the word APFEL. Reply only: ok"))
    a.warte(ist_result)
    n1 = len(a.events)
    a.send(user("Also remember the word BIRNE. Reply only: ok"))
    a.warte(ist_result)
    # Unbekannter control_request: listet die Fehlermeldung gueltige Subtypes?
    a.send({"type": "control_request", "request_id": "unbekannt-1", "request": {"subtype": "rewind_conversation"}})
    a.warte(lambda m: m.get("type") == "control_response", 20)
    a.ende()
    sid = a.sid()
    asst1 = [m["uuid"] for m in a.events[:n1] if isinstance(m, dict) and m.get("type") == "assistant"]
    user2 = [m["uuid"] for m in a.events[n1:] if isinstance(m, dict) and m.get("type") == "user" and m.get("isReplay")]
    print("sid", sid, "assistant1", asst1, "user2", user2)
    frage = "List every word I asked you to remember in this conversation, comma separated, nothing else."
    erg = {}
    for name, extra in (("q3_rewind_b_at", ["--resume", sid, "--resume-session-at", asst1[-1]]),
                        ("q3_rewind_c_plain", ["--resume", sid]),
                        ("q3_rewind_d_fork_at", ["--resume", sid, "--resume-session-at", asst1[-1], "--fork-session"])):
        r = Lauf(name, PROJ + extra)
        r.send(user(frage))
        r.warte(ist_result)
        code = r.ende()
        erg[name] = (code, r.sid(), texte(r)[-1:] if texte(r) else None)
        print(name, "exit", code, "sid", r.sid(), "antwort", erg[name][2])
    t = lambda n: " ".join(erg[n][2] or []).upper()
    ok = "APFEL" in t("q3_rewind_b_at") and "BIRNE" not in t("q3_rewind_b_at")
    return 0 if ok else 1


def q3_ctl():
    """control_request rewind_conversation (in q3_rewind entdeckt) im laufenden Prozess.
    Lauf 1 (q3_ctl_lauf1.ndjson): Ziel = replay-uuid der user-Nachricht BIRNE -> "stale target".
    Lauf 2 (q3_ctl_lauf2.ndjson): eigene uuids, Ziel BIRNE sofort nach result -> "turn running",
    Ziel assistant-uuid -> "target not found".
    Lauf 3 (q3_ctl_lauf3.ndjson): 3 s Pause, Ziel BIRNE -> "stale target", Ziel KIRSCHE -> rewound.
    Lauf 4 (hier): Kette BIRNE (stale), KIRSCHE, dann BIRNE (jetzt letzte) -> erwartet nur APFEL."""
    import uuid as U
    r = Lauf("q3_ctl", PROJ + ["--replay-user-messages"])
    ids, asst = {}, {}
    for wort in ("APFEL", "BIRNE", "KIRSCHE"):
        ids[wort] = str(U.uuid4()); n = len(r.events)
        r.send(user(f"Remember the word {wort}. Reply only: ok", ids[wort]))
        r.warte(ist_result)
        asst[wort] = [m["uuid"] for m in r.events[n:] if isinstance(m, dict) and m.get("type") == "assistant"]
    replay = [m["uuid"] for m in r.alle("user") if m.get("isReplay")]
    print("eigene uuids:", ids, "replay-uuids:", replay)
    antworten = []
    time.sleep(3)
    for i, ziel in enumerate((ids["BIRNE"], ids["KIRSCHE"], ids["BIRNE"])):
        r.send({"type": "control_request", "request_id": f"rw-{i}",
                "request": {"subtype": "rewind_conversation", "target_message_uuid": ziel}})
        a = r.warte(lambda m: m.get("type") == "control_response" and m["response"].get("request_id") == f"rw-{i}", 30)
        antworten.append(a); print("ziel", ziel, "->", json.dumps(a))
    r.send(user("List every word I asked you to remember in this conversation, comma separated, nothing else."))
    r.warte(ist_result)
    code = r.ende()
    print("letzte antwort:", texte(r)[-1:], "exit", code, "sid", r.sid())
    ok = [bool(a and a["response"].get("response", {}).get("rewound")) for a in antworten] == [False, True, True]
    return 0 if ok and "BIRNE" not in " ".join(texte(r)[-1:]).upper() else 1


def q5_hooks():
    hook = {"hooks": {"UserPromptSubmit": [{"hooks": [{"type": "command",
            "command": "python3 -I '" + os.path.join(TESTDATEN, "hook_kontext.py") + "'"}]}]}}
    r = Lauf("q5_hooks", PROJ + ["--include-hook-events", "--settings", json.dumps(hook)], {"MITSCHNITT_DIR": DATEN})
    r.send(user("What is the Kennwort (password) mentioned in your context? Answer with one word, or NONE."))
    r.warte(ist_result)
    code = r.ende()
    hooks = [(m.get("subtype"), m.get("hook_event"), m.get("hook_name")) for m in r.alle("system")
             if str(m.get("subtype", "")).startswith("hook")]
    antwort = " ".join(texte(r))
    print("hook-events:", hooks, "antwort:", antwort, "exit", code, "sid", r.sid())
    return 0 if "QUITTE" in antwort.upper() else 1


def q5_mods_q6():
    """Volle Nutzer-Einstellungen (keine --setting-sources): Plugins/Mods, Nutzer-Hooks, usage und /context."""
    r = Lauf("q5_mods_q6", BASIS + ["--include-hook-events", "--permission-mode", "default"])
    r.send(user("Reply with the single word OK."))
    r.warte(ist_result)
    r.send(user("/context"))
    r.warte(ist_result)
    code = r.ende()
    init = (r.alle("system", "init") or [{}])[0]
    print("plugins:", init.get("plugins"))
    print("pane in slash_commands:", "pane" in (init.get("slash_commands") or []))
    print("hooks:", sorted({(m.get("hook_event"), m.get("hook_name")) for m in r.alle("system")
                            if str(m.get("subtype", "")).startswith("hook")}))
    sid = r.sid()
    for endung in ("modus", "befehle.json"):
        p = os.path.expanduser(f"~/.claude/leitstand/{sid}.{endung}")
        print(p, "existiert:", os.path.exists(p))
    asst = [m for m in r.alle("assistant") if m["message"].get("model") != "<synthetic>"]
    if asst: print("letzte assistant.usage:", json.dumps(asst[-1]["message"].get("usage")))
    for res in r.alle("result"):
        print("result.usage:", json.dumps(res.get("usage")), "modelUsage:", json.dumps(res.get("modelUsage")))
    print("exit", code, "sid", sid)
    return code


if __name__ == "__main__":
    os.makedirs(DATEN, exist_ok=True)
    sc = sys.argv[1]
    fn = {"q1_kontrolle": lambda: ja_immer("q1_kontrolle", None), "q1_session": lambda: ja_immer("q1_session", "session"),
          "q1_local": q1_local, "q2_mcp": q2_mcp, "q3_rewind": q3_rewind, "q3_ctl": q3_ctl,"q5_hooks": q5_hooks,
          "q5_mods_q6": q5_mods_q6}[sc]
    sys.exit(fn())
