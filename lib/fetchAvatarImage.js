'use strict';

const dns = require('dns').promises;
const net = require('net');
const axios = require('axios');
const ssrfFilter = require('ssrf-req-filter');

const MAX_AVATAR_BYTES = 5 * 1024 * 1024;
const SAFE_PUBLIC_URL_PATTERN = /^https?:\/\/(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}(?::[1-9]\d{0,4})?(?:\/[^\s]*)?$/i;

function isPrivateOrReservedIp(address) {
  if (net.isIPv4(address)) {
    const [a, b] = address.split('.').map(Number);
    if (a === 127 || a === 10 || a === 0) {
      return true;
    }
    if (a === 172 && b >= 16 && b <= 31) {
      return true;
    }
    if (a === 192 && b === 168) {
      return true;
    }
    if (a === 169 && b === 254) {
      return true;
    }
    return false;
  }

  if (net.isIPv6(address)) {
    const normalized = address.toLowerCase();
    return (
      normalized === '::1'
      || normalized.startsWith('fe80:')
      || normalized.startsWith('fc')
      || normalized.startsWith('fd')
    );
  }

  return true;
}

async function assertSafeFetchUrl(parsedUrl) {
  const hostname = parsedUrl.hostname;

  if (!hostname) {
    const error = new Error('Invalid url');
    error.status = 400;
    throw error;
  }

  const loweredHostname = hostname.toLowerCase();
  if (
    loweredHostname === 'localhost'
    || loweredHostname.endsWith('.localhost')
    || loweredHostname.endsWith('.local')
  ) {
    const error = new Error('url host is not allowed');
    error.status = 400;
    throw error;
  }

  if (net.isIP(hostname)) {
    const error = new Error('url host is not allowed');
    error.status = 400;
    throw error;
  }

  const records = await dns.lookup(hostname, { all: true });
  if (records.length === 0) {
    const error = new Error('url host could not be resolved');
    error.status = 400;
    throw error;
  }

  for (const record of records) {
    if (isPrivateOrReservedIp(record.address)) {
      const error = new Error('url host is not allowed');
      error.status = 400;
      throw error;
    }
  }
}

function parseAndValidateAvatarUrl(rawUrl) {
  if (typeof rawUrl !== 'string' || rawUrl.length === 0 || rawUrl.length > 2048) {
    const error = new Error('Invalid url');
    error.status = 400;
    throw error;
  }

  if (!SAFE_PUBLIC_URL_PATTERN.test(rawUrl)) {
    const error = new Error('Invalid url');
    error.status = 400;
    throw error;
  }

  let parsedUrl;
  try {
    parsedUrl = new URL(rawUrl);
  } catch {
    const error = new Error('Invalid url');
    error.status = 400;
    throw error;
  }

  if (!['http:', 'https:'].includes(parsedUrl.protocol)) {
    const error = new Error('url must use http or https');
    error.status = 400;
    throw error;
  }

  return parsedUrl;
}

async function fetchAvatarImage(rawUrl) {
  const parsedUrl = parseAndValidateAvatarUrl(rawUrl);
  await assertSafeFetchUrl(parsedUrl);

  const safeUrl = parsedUrl.href;
  const ssrfAgent = ssrfFilter(safeUrl);

  const response = await axios.get(safeUrl, {
    responseType: 'arraybuffer',
    timeout: 30_000,
    maxContentLength: MAX_AVATAR_BYTES,
    maxBodyLength: MAX_AVATAR_BYTES,
    maxRedirects: 0,
    httpAgent: ssrfAgent,
    httpsAgent: ssrfAgent,
    validateStatus: (status) => status >= 200 && status < 300,
  });

  return response.data;
}

module.exports = {
  fetchAvatarImage,
};
