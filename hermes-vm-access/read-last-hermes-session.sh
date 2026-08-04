#!/usr/bin/env bash
#
# read-last-hermes-session.sh
#
# Print the most recent Hermes agent session (transcript) plus recent log
# activity, so you can see what the last/live session was doing and where it
# got stuck. Run this ON the VM where Hermes lives.
#
# Hermes stores state under $HERMES_HOME (default ~/.hermes):
#   - state.db              SQLite: `sessions` + `messages` tables
#   - sessions/<id>.jsonl   per-session transcript files
#   - logs/agent.log        main activity log
#
# Usage:
#   ./read-last-hermes-session.sh              # newest session
#   ./read-last-hermes-session.sh -n 3         # 3 newest sessions
#   ./read-last-hermes-session.sh -s <id>      # a specific session id
#   ./read-last-hermes-session.sh --log-lines 200
#
# Env:
#   HERMES_HOME   override the ~/.hermes location (respected by Hermes itself)

set -euo pipefail

HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"
DB="$HERMES_HOME/state.db"
SESSIONS_DIR="$HERMES_HOME/sessions"
LOG="$HERMES_HOME/logs/agent.log"

N=1
SESSION_ID=""
LOG_LINES=120

usage() { sed -n '2,25p' "$0"; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    -n|--num)       N="${2:?}"; shift 2 ;;
    -s|--session)   SESSION_ID="${2:?}"; shift 2 ;;
    --log-lines)    LOG_LINES="${2:?}"; shift 2 ;;
    -h|--help)      usage 0 ;;
    *) echo "Unknown arg: $1" >&2; usage 1 ;;
  esac
done

hr() { printf '%s\n' "----------------------------------------------------------------------"; }

if [ ! -d "$HERMES_HOME" ]; then
  echo "HERMES_HOME not found: $HERMES_HOME" >&2
  echo "Set HERMES_HOME or run this on the VM where Hermes is installed." >&2
  exit 1
fi

echo "HERMES_HOME : $HERMES_HOME"
echo "state.db    : $([ -f "$DB" ] && echo present || echo MISSING)"
echo "sessions/   : $([ -d "$SESSIONS_DIR" ] && echo present || echo MISSING)"
echo "agent.log   : $([ -f "$LOG" ] && echo present || echo MISSING)"
hr

# ---------------------------------------------------------------------------
# Preferred path: query the SQLite state.db
# ---------------------------------------------------------------------------
dump_from_db() {
  local ids
  if [ -n "$SESSION_ID" ]; then
    ids="$SESSION_ID"
  else
    # Column names vary slightly across versions; `id` + `started_at` are stable
    # and there is an index idx_sessions_started ON sessions(started_at DESC).
    ids="$(sqlite3 "$DB" \
      "SELECT id FROM sessions ORDER BY started_at DESC LIMIT $N;" 2>/dev/null)" || return 1
  fi

  [ -n "$ids" ] || return 1

  local sid
  while IFS= read -r sid; do
    [ -n "$sid" ] || continue
    echo "### SESSION $sid"
    sqlite3 -cmd ".mode list" -cmd ".headers off" "$DB" \
      "SELECT '  ' || key || ' = ' || value
         FROM (SELECT 'id' key, id value FROM sessions WHERE id='$sid'
               UNION ALL SELECT 'started_at', started_at FROM sessions WHERE id='$sid'
               UNION ALL SELECT 'title', COALESCE(title,'') FROM sessions WHERE id='$sid');" \
      2>/dev/null || true
    echo "  --- messages (oldest first) ---"
    # role/content are the stable message columns; created_at orders them.
    sqlite3 -cmd ".mode list" -cmd ".separator ': '" "$DB" \
      "SELECT upper(role), substr(content,1,4000)
         FROM messages WHERE session_id='$sid'
         ORDER BY created_at ASC;" 2>/dev/null \
      | sed 's/^/  /' || echo "  (could not read messages table)"
    hr
  done <<< "$ids"
  return 0
}

# ---------------------------------------------------------------------------
# Fallback path: newest sessions/*.jsonl transcript file(s)
# ---------------------------------------------------------------------------
dump_from_jsonl() {
  [ -d "$SESSIONS_DIR" ] || return 1
  local files
  if [ -n "$SESSION_ID" ]; then
    files="$SESSIONS_DIR/$SESSION_ID.jsonl"
    [ -f "$files" ] || files="$SESSIONS_DIR/$SESSION_ID.json"
  else
    files="$(ls -1t "$SESSIONS_DIR"/*.jsonl 2>/dev/null | head -n "$N")" || return 1
  fi
  [ -n "$files" ] || return 1

  local f
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    echo "### TRANSCRIPT $f"
    if command -v jq >/dev/null 2>&1; then
      jq -r 'try ((.role // .type // "?") + ": " + ((.content // .text // .message // .) | tostring)) catch .' "$f" \
        | cut -c1-4000 | sed 's/^/  /'
    else
      sed 's/^/  /' "$f"
    fi
    hr
  done <<< "$files"
  return 0
}

if command -v sqlite3 >/dev/null 2>&1 && [ -f "$DB" ] && dump_from_db; then
  :
elif dump_from_jsonl; then
  echo "(read from sessions/ transcript files; install sqlite3 for the richer DB view)"
  hr
else
  echo "Could not read any session transcript."
  echo "Tip: inside the Hermes CLI you can also run '/sessions' or '/resume'."
  hr
fi

# ---------------------------------------------------------------------------
# Recent log activity
# ---------------------------------------------------------------------------
if [ -f "$LOG" ]; then
  echo "### last $LOG_LINES lines of agent.log"
  tail -n "$LOG_LINES" "$LOG" | sed 's/^/  /'
else
  echo "(no agent.log at $LOG)"
fi
