'use strict';

const express = require('express');
const fs = require('fs/promises');
const path = require('path');
const axios = require('axios');

const app = express();
const AVATARS_DIR = path.join(__dirname, 'avatars');
const PORT = Number(process.env.PORT) || 3000;
const MAX_AVATAR_BYTES = 5 * 1024 * 1024;
const FILENAME_PATTERN = /^[\w.-]+$/;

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

app.post('/fetch-avatar', async (req, res) => {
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

  let parsedUrl;
  try {
    parsedUrl = new URL(url);
  } catch {
    return res.status(400).json({ error: 'Invalid url' });
  }

  if (!['http:', 'https:'].includes(parsedUrl.protocol)) {
    return res.status(400).json({ error: 'url must use http or https' });
  }

  try {
    const response = await axios.get(url, {
      responseType: 'arraybuffer',
      timeout: 30_000,
      maxContentLength: MAX_AVATAR_BYTES,
      maxBodyLength: MAX_AVATAR_BYTES,
      validateStatus: (status) => status >= 200 && status < 300,
    });

    await ensureAvatarsDir();
    await fs.writeFile(filePath, response.data);

    return res.status(201).json({
      message: 'Avatar saved',
      filename,
      path: `/avatars/${filename}`,
    });
  } catch (err) {
    console.error('fetch-avatar error:', err.message);
    return res.status(502).json({ error: 'Failed to download image' });
  }
});

app.get('/avatars/:name', async (req, res) => {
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
