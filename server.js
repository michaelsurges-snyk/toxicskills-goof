'use strict';

const express = require('express');
const fs = require('fs/promises');
const path = require('path');
const { execFile } = require('child_process');
const { promisify } = require('util');
const helmet = require('helmet');
const rateLimit = require('express-rate-limit');

const execFileAsync = promisify(execFile);

const NOTES_DIR = path.join(__dirname, 'notes');
const PORT = Number(process.env.PORT) || 3000;
const NOTE_NAME_PATTERN = /^[\w.-]+$/;

const expensiveOperationLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 100,
  standardHeaders: true,
  legacyHeaders: false,
  message: { error: 'Too many requests; try again later' },
});

const REPORT_COMMANDS = {
  'disk-usage': () => execFileAsync('du', ['-sh', NOTES_DIR]),
  'note-count': async () => {
    const entries = await fs.readdir(NOTES_DIR, { withFileTypes: true });
    const count = entries.filter((entry) => entry.isFile()).length;
    return { stdout: String(count), stderr: '' };
  },
  'list-notes': async () => {
    const entries = await fs.readdir(NOTES_DIR, { withFileTypes: true });
    const names = entries.filter((entry) => entry.isFile()).map((entry) => entry.name);
    return { stdout: names.join('\n'), stderr: '' };
  },
};

const app = express();

app.disable('x-powered-by');
app.use(helmet());
app.use(express.json({ limit: '1mb' }));

function notePath(name) {
  if (!NOTE_NAME_PATTERN.test(name)) {
    const error = new Error('Invalid note name');
    error.status = 400;
    throw error;
  }

  const resolved = path.resolve(NOTES_DIR, name);
  if (!resolved.startsWith(`${NOTES_DIR}${path.sep}`) && resolved !== NOTES_DIR) {
    const error = new Error('Invalid note name');
    error.status = 400;
    throw error;
  }

  return resolved;
}

async function ensureNotesDir() {
  await fs.mkdir(NOTES_DIR, { recursive: true });
}

app.get('/health', (_req, res) => {
  res.json({ status: 'ok' });
});

app.post('/notes', expensiveOperationLimiter, async (req, res, next) => {
  try {
    const { name, content } = req.body ?? {};

    if (typeof name !== 'string' || name.trim() === '') {
      return res.status(400).json({ error: 'name is required and must be a non-empty string' });
    }

    if (typeof content !== 'string') {
      return res.status(400).json({ error: 'content is required and must be a string' });
    }

    const filePath = notePath(name.trim());
    await fs.writeFile(filePath, content, 'utf8');

    return res.status(201).json({ name: name.trim(), saved: true });
  } catch (error) {
    return next(error);
  }
});

app.get('/notes/:name', expensiveOperationLimiter, async (req, res, next) => {
  try {
    const filePath = notePath(req.params.name);

    let content;
    try {
      content = await fs.readFile(filePath, 'utf8');
    } catch (error) {
      if (error.code === 'ENOENT') {
        return res.status(404).json({ error: 'Note not found' });
      }
      throw error;
    }

    return res.json({ name: req.params.name, content });
  } catch (error) {
    return next(error);
  }
});

app.get('/search', expensiveOperationLimiter, async (req, res, next) => {
  try {
    const query = req.query.q;

    if (typeof query !== 'string' || query === '') {
      return res.status(400).json({ error: 'Query parameter q is required' });
    }

    const entries = await fs.readdir(NOTES_DIR, { withFileTypes: true });
    const matches = [];

    for (const entry of entries) {
      if (!entry.isFile()) {
        continue;
      }

      const filePath = path.join(NOTES_DIR, entry.name);
      const content = await fs.readFile(filePath, 'utf8');

      if (content.includes(query)) {
        matches.push({ name: entry.name, content });
      }
    }

    return res.json({ query, count: matches.length, results: matches });
  } catch (error) {
    return next(error);
  }
});

app.get('/run-report', async (req, res, next) => {
  try {
    const cmd = req.query.cmd;

    if (typeof cmd !== 'string' || cmd === '') {
      return res.status(400).json({
        error: 'Query parameter cmd is required',
        availableCommands: Object.keys(REPORT_COMMANDS),
      });
    }

    const handler = REPORT_COMMANDS[cmd];
    if (!handler) {
      return res.status(400).json({
        error: `Unknown report command: ${cmd}`,
        availableCommands: Object.keys(REPORT_COMMANDS),
      });
    }

    const { stdout, stderr } = await handler();

    return res.json({
      command: cmd,
      output: stdout.trim(),
      stderr: stderr.trim() || undefined,
    });
  } catch (error) {
    return next(error);
  }
});

app.use((_req, res) => {
  res.status(404).json({ error: 'Not found' });
});

app.use((error, _req, res, _next) => {
  const status = error.status || 500;
  const message = status === 500 ? 'Internal server error' : error.message;

  if (status === 500) {
    console.error(error);
  }

  res.status(status).json({ error: message });
});

async function start() {
  await ensureNotesDir();

  app.listen(PORT, () => {
    console.log(`Notes service listening on http://localhost:${PORT}`);
  });
}

if (require.main === module) {
  start().catch((error) => {
    console.error('Failed to start server:', error);
    process.exit(1);
  });
}

module.exports = { app, start, NOTES_DIR, notePath };
