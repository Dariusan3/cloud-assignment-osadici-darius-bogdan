import { useCallback, useEffect, useState } from "react";

// The API URL comes from public/config.js at runtime, so the same build works everywhere.
const API = window.APP_CONFIG?.apiUrl ?? "";
const MAX = 500;
const COLORS = ["yellow", "mint", "pink", "blue", "lilac"];
const PINS_KEY = "sticky.pinned";

async function request(path, options) {
  const res = await fetch(`${API}${path}`, options);
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.status === 204 ? null : res.json();
}

// "3 min ago" for recent notes, a normal date for older ones.
function timeAgo(date) {
  const sec = Math.round((Date.now() - new Date(date)) / 1000);
  if (sec < 60) return "just now";
  if (sec < 3600) return `${Math.floor(sec / 60)} min ago`;
  if (sec < 86400) return `${Math.floor(sec / 3600)} h ago`;
  return new Date(date).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });
}

// Pins are only a view preference, so they stay in the browser (the API has no field for them).
function loadPins() {
  try {
    return JSON.parse(localStorage.getItem(PINS_KEY)) ?? [];
  } catch {
    return [];
  }
}

function useTheme() {
  const [theme, setTheme] = useState(() => document.documentElement.dataset.theme || "light");
  useEffect(() => {
    document.documentElement.dataset.theme = theme;
    localStorage.setItem("sticky.theme", theme);
  }, [theme]);
  return [theme, () => setTheme((t) => (t === "dark" ? "light" : "dark"))];
}

export default function App() {
  const [theme, toggleTheme] = useTheme();
  const [info, setInfo] = useState(undefined); // undefined = checking, null = offline
  const [notes, setNotes] = useState([]);
  const [pins, setPins] = useState(loadPins);
  const [text, setText] = useState("");
  const [error, setError] = useState(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [deleting, setDeleting] = useState(null);
  const [editing, setEditing] = useState(null); // { id, text } while a note is being edited

  const checkApi = useCallback(() => {
    request("/api/message").then(setInfo).catch(() => setInfo(null));
  }, []);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      setNotes(await request("/api/notes"));
      setError(null);
    } catch (e) {
      setError(`Can't load notes, the API is not reachable (${e.message}).`);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    checkApi();
    load();
    const timer = setInterval(checkApi, 30000);
    return () => clearInterval(timer);
  }, [checkApi, load]);

  useEffect(() => {
    localStorage.setItem(PINS_KEY, JSON.stringify(pins));
  }, [pins]);

  async function add(e) {
    e.preventDefault();
    if (!text.trim() || saving) return;
    const sent = text;
    setSaving(true);
    try {
      const note = await request("/api/notes", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ text: sent }),
      });
      setNotes((list) => [note, ...list]);
      // only clear the box if the user didn't start typing something new meanwhile
      setText((current) => (current === sent ? "" : current));
      setError(null);
    } catch (err) {
      setError(`Could not save the note (${err.message}).`);
    } finally {
      setSaving(false);
    }
  }

  async function remove(id) {
    setDeleting(id);
    try {
      await request(`/api/notes/${id}`, { method: "DELETE" });
      setNotes((list) => list.filter((n) => n.id !== id));
      setPins((p) => p.filter((x) => x !== id));
    } catch (err) {
      setError(`Could not delete the note (${err.message}).`);
    } finally {
      setDeleting(null);
    }
  }

  async function saveEdit() {
    const { id, text: newText } = editing;
    const old = notes.find((n) => n.id === id);
    if (!newText.trim() || newText.trim() === old?.text) return setEditing(null);
    try {
      const updated = await request(`/api/notes/${id}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ text: newText }),
      });
      setNotes((list) => list.map((n) => (n.id === id ? updated : n)));
      setEditing(null);
      setError(null);
    } catch (err) {
      setError(`Could not update the note (${err.message}).`);
    }
  }

  function onEditKeyDown(e) {
    if (e.key === "Escape") setEditing(null);
    if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) saveEdit();
  }

  function togglePin(id) {
    setPins((p) => (p.includes(id) ? p.filter((x) => x !== id) : [id, ...p]));
  }

  // Ctrl/Cmd + Enter sends the note, plain Enter adds a new line.
  function onKeyDown(e) {
    if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) add(e);
  }

  const sorted = [...notes].sort((a, b) => pins.includes(b.id) - pins.includes(a.id));
  const left = MAX - text.length;

  return (
    <div className="page">
      <header className="top">
        <div>
          <h1>
            Sticky<span className="pin-dot" aria-hidden="true" />
          </h1>
          <p className="tagline">{info?.message ?? "Notes that live in the cloud"}</p>
        </div>
        <button
          className="theme-toggle"
          onClick={toggleTheme}
          aria-label={`Switch to ${theme === "dark" ? "light" : "dark"} mode`}
          title="Toggle theme"
        >
          {theme === "dark" ? "☀" : "☾"}
        </button>
      </header>

      <form className="composer" onSubmit={add}>
        <label htmlFor="note-text" className="label">
          New note
        </label>
        <textarea
          id="note-text"
          value={text}
          onChange={(e) => setText(e.target.value)}
          onKeyDown={onKeyDown}
          placeholder="Write something worth remembering…"
          maxLength={MAX}
          rows={3}
          aria-describedby="note-hint"
        />
        <div className="composer-bar">
          <span id="note-hint" className={`hint ${left < 50 ? "warn" : ""}`}>
            {left} characters left · Ctrl+Enter to add
          </span>
          <button type="submit" disabled={!text.trim() || saving}>
            {saving ? "Saving…" : "Stick it"}
          </button>
        </div>
      </form>

      {error && (
        <div className="error" role="alert">
          <span>{error}</span>
          <button onClick={() => { checkApi(); load(); }}>Retry</button>
        </div>
      )}

      {loading && notes.length === 0 ? (
        <ul className="board" aria-busy="true" aria-label="Loading notes">
          {[0, 1, 2].map((i) => (
            <li key={i} className="note skeleton" />
          ))}
        </ul>
      ) : !error && notes.length === 0 ? (
        <div className="empty">
          <p className="empty-title">The board is empty</p>
          <p>Write your first note above. It is saved in Postgres, so it survives a reload.</p>
        </div>
      ) : (
        <ul className="board">
          {sorted.map((n) => {
            const pinned = pins.includes(n.id);
            return (
              <li
                key={n.id}
                className={`note ${COLORS[Number(n.id) % COLORS.length]} ${pinned ? "pinned" : ""}`}
                style={{ "--tilt": `${(Number(n.id) % 5) - 2}deg` }}
              >
                {editing?.id === n.id ? (
                  <div className="edit">
                    <textarea
                      value={editing.text}
                      onChange={(e) => setEditing({ id: n.id, text: e.target.value })}
                      onKeyDown={onEditKeyDown}
                      maxLength={MAX}
                      aria-label="Note text"
                      autoFocus
                    />
                    <div className="edit-actions">
                      <button onClick={() => setEditing(null)}>Cancel</button>
                      <button className="save" onClick={saveEdit} disabled={!editing.text.trim()}>
                        Save
                      </button>
                    </div>
                  </div>
                ) : (
                  <p onDoubleClick={() => setEditing({ id: n.id, text: n.text })} title="Double-click to edit">
                    {n.text}
                  </p>
                )}
                <footer>
                  <time dateTime={n.created_at} title={new Date(n.created_at).toLocaleString()}>
                    {timeAgo(n.created_at)}
                  </time>
                  <div className="actions">
                    <button
                      onClick={() => togglePin(n.id)}
                      aria-pressed={pinned}
                      aria-label={pinned ? "Unpin note" : "Pin note"}
                      title={pinned ? "Unpin" : "Pin to top"}
                    >
                      {pinned ? "📌" : "📍"}
                    </button>
                    <button
                      onClick={() => setEditing({ id: n.id, text: n.text })}
                      aria-label="Edit note"
                      title="Edit"
                    >
                      ✎
                    </button>
                    <button
                      onClick={() => remove(n.id)}
                      disabled={deleting === n.id}
                      aria-label="Delete note"
                      title="Delete"
                    >
                      ✕
                    </button>
                  </div>
                </footer>
              </li>
            );
          })}
        </ul>
      )}

      <footer className="bottom">
        <span className="status" aria-live="polite">
          <span className={`dot ${info === undefined ? "wait" : info ? "ok" : "bad"}`} aria-hidden="true" />
          {info === undefined ? "Checking API…" : info ? "API online" : "API offline"}
        </span>
        {info && <span>version {info.version.slice(0, 7)}</span>}
        <span>{notes.length} {notes.length === 1 ? "note" : "notes"}</span>
        <span className="stack">static site · container API · managed Postgres</span>
      </footer>
    </div>
  );
}
