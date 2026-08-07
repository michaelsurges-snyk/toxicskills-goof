'use strict';

const express = require('express');
const fs = require('fs/promises');
const path = require('path');
const rateLimit = require('express-rate-limit');
const { fetchAvatarImage } = require('./lib/fetchAvatarImage');

const app = express();
const AVATARS_DIR = path.join(__dirname, 'avatars');
const PORT = Number(process.env.PORT) || 3000;
const FILENAME_PATTERN = /^[\w.-]+$/;

const avatarOperationLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 100,
  standardHeaders: true,
  legacyHeaders: false,
  message: { error: 'Too many requests; try again later' },
});

app.disable('x-powered-by');
app.use(express.json({ limit: '16kb' }));

function resolveAvatarPath(name) {
  if (!FILENAME_PATTERN.test(name)) {
    const error = new Error('Invalid filename');
    error.status = 400;
    throw error;
  }

  const filePath = path.resolve(AVATARS_DIR, name);
  if (!filePath.startsWith(`${AVATARS_DIR}${path.sep}`)) {
    const error = new Error('Invalid filename');
    error.status = 400;
    throw error;
  }

  return filePath;
}

async function ensureAvatarsDir() {
  await fs.mkdir(AVATARS_DIR, { recursive: true });
}

app.post('/fetch-avatar', avatarOperationLimiter, async (req, res) => {
  const { url, filename } = req.body;

  if (!url || !filename) {
    return res.status(400).json({ error: 'url and filename are required' });
  }

  let filePath;
  try {
    filePath = resolveAvatarPath(filename);
  } catch (err) {
    return res.status(err.status || 400).json({ error: err.message });
  }

  try {
    const imageData = await fetchAvatarImage(url);
    await ensureAvatarsDir();
    await fs.writeFile(filePath, imageData);

    return res.status(201).json({
      message: 'Avatar saved',
      filename,
      path: `/avatars/${filename}`,
    });
  } catch (err) {
    if (err.status === 400) {
      return res.status(400).json({ error: err.message });
    }

    console.error('fetch-avatar error:', err.message);
    return res.status(502).json({ error: 'Failed to download image' });
  }
});

app.get('/avatars/:name', avatarOperationLimiter, async (req, res) => {
  let filePath;
  try {
    filePath = resolveAvatarPath(req.params.name);
  } catch (err) {
    return res.status(err.status || 400).json({ error: err.message });
  }

  try {
    await fs.access(filePath);
    return res.sendFile(filePath);
  } catch {
    return res.status(404).json({ error: 'Avatar not found' });
  }
});

app.listen(PORT, () => {
  console.log(`Server listening on http://localhost:${PORT}`);
});
