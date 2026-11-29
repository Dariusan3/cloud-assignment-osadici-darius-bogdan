import express from "express";
import cors from "cors";
import pg from "pg";

// All configuration comes from environment variables (12-factor): nothing is hard-coded.
const PORT = Number(process.env.PORT ?? 8080);
const APP_MESSAGE = process.env.APP_MESSAGE ?? "Hello from the API";
const APP_VERSION = process.env.APP_VERSION ?? "dev";
const CORS_ORIGIN = process.env.CORS_ORIGIN ?? "http://localhost:3000";
const DB_URL = process.env.DB_URL; // postgres://user:password@host:5432/db  (required)
const DB_SSL = process.env.DB_SSL === "true"; // Azure Database for PostgreSQL requires TLS

if (!DB_URL) {
  console.error(JSON.stringify({ level: "error", msg: "DB_URL is required" }));
  process.exit(1);
}

const pool = new pg.Pool({
  connectionString: DB_URL,
  // Verify the server certificate (Azure's CA is in Node's built-in list), so nobody can impersonate the DB.
  ssl: DB_SSL ? { rejectUnauthorized: true } : undefined,
  max: 5,
});

// The API keeps no state: notes live in the managed Postgres, so containers can die at any time.
async function initDb() {
  await pool.query(`
    CREATE TABLE IF NOT EXISTS notes (
      id         BIGSERIAL PRIMARY KEY,
      text       TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    )`);
}

const app = express();
app.disable("x-powered-by");
app.use(cors({ origin: CORS_ORIGIN, methods: ["GET", "POST", "PATCH", "DELETE"] }));
app.use(express.json({ limit: "4kb" }));

// Structured logs to stdout (a platform collects them; never write log files).
app.use((req, res, next) => {
  res.on("finish", () =>
    console.log(JSON.stringify({ level: "info", method: req.method, path: req.path, status: res.statusCode }))
  );
  next();
});

app.get("/api/message", (_req, res) => res.json({ message: APP_MESSAGE, version: APP_VERSION }));

app.get("/api/notes", async (_req, res, next) => {
  try {
    const { rows } = await pool.query("SELECT id, text, created_at FROM notes ORDER BY id DESC LIMIT 100");
    res.json(rows);
  } catch (err) {
    next(err);
  }
});

app.post("/api/notes", async (req, res, next) => {
  try {
    const text = typeof req.body?.text === "string" ? req.body.text.trim() : "";
    if (text.length < 1 || text.length > 500) {
      return res.status(400).json({ error: "text must be 1-500 characters" });
    }
    const { rows } = await pool.query(
      "INSERT INTO notes (text) VALUES ($1) RETURNING id, text, created_at",
      [text]
    );
    res.status(201).json(rows[0]);
  } catch (err) {
    next(err);
  }
});

// Edit a note's text (same rules as when creating it).
app.patch("/api/notes/:id", async (req, res, next) => {
  try {
    if (!/^\d+$/.test(req.params.id)) return res.status(400).json({ error: "invalid id" });
    const text = typeof req.body?.text === "string" ? req.body.text.trim() : "";
    if (text.length < 1 || text.length > 500) {
      return res.status(400).json({ error: "text must be 1-500 characters" });
    }
    const { rows } = await pool.query(
      "UPDATE notes SET text = $1 WHERE id = $2 RETURNING id, text, created_at",
      [text, req.params.id]
    );
    if (!rows.length) return res.status(404).json({ error: "not found" });
    res.json(rows[0]);
  } catch (err) {
    next(err);
  }
});

app.delete("/api/notes/:id", async (req, res, next) => {
  try {
    if (!/^\d+$/.test(req.params.id)) return res.status(400).json({ error: "invalid id" });
    const { rowCount } = await pool.query("DELETE FROM notes WHERE id = $1", [req.params.id]);
    res.sendStatus(rowCount ? 204 : 404);
  } catch (err) {
    next(err);
  }
});

app.get("/livez", (_req, res) => res.sendStatus(200));
app.get("/readyz", async (_req, res) => {
  try {
    await pool.query("SELECT 1");
    res.sendStatus(200);
  } catch {
    res.sendStatus(503);
  }
});

// eslint-disable-next-line no-unused-vars
app.use((err, _req, res, _next) => {
  console.error(JSON.stringify({ level: "error", msg: err.message }));
  res.status(500).json({ error: "internal error" });
});

await initDb();
const server = app.listen(PORT, () =>
  console.log(JSON.stringify({ level: "info", msg: "starting API", port: PORT, version: APP_VERSION }))
);

// Graceful shutdown: containers are replaced on every deploy (SIGTERM).
for (const sig of ["SIGTERM", "SIGINT"]) {
  process.on(sig, () => {
    console.log(JSON.stringify({ level: "info", msg: "shutting down", signal: sig }));
    server.close(async () => {
      await pool.end();
      process.exit(0);
    });
  });
}
