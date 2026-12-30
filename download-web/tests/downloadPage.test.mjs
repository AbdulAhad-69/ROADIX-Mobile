import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile, stat } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const testDir = path.dirname(fileURLToPath(import.meta.url));
const webRoot = path.resolve(testDir, '..');
const repoRoot = path.resolve(webRoot, '..');

const APK_URL =
  'https://github.com/AbdulAhad-69/ROADIX-Mobile/releases/download/v0.9.0-alpha/ROADIX-0.9.0-alpha.apk';
const RELEASE_NOTES_URL =
  'https://github.com/AbdulAhad-69/ROADIX-Mobile/releases/tag/v0.9.0-alpha';

test('index.html contains exact ROADIX v0.9.0-alpha download URLs and SHA-256 checksum', async () => {
  const html = await readFile(path.join(webRoot, 'index.html'), 'utf8');
  const shaFile = await readFile(
    path.join(repoRoot, 'releases', 'ROADIX-0.9.0-alpha.apk.sha256'),
    'utf8',
  );
  const expectedHash = shaFile.trim().split(/\s+/)[0];

  assert.match(expectedHash, /^[a-f0-9]{64}$/, 'release sha256 file must contain a 64-char hex digest');
  assert.ok(html.includes(APK_URL), 'index.html must include exact APK download URL');
  assert.ok(html.includes(RELEASE_NOTES_URL), 'index.html must include exact release notes URL');
  assert.ok(html.includes(expectedHash), 'index.html must include exact SHA-256 digest');
});

test('all referenced ./assets/* files exist and are non-empty', async () => {
  const [html, js] = await Promise.all([
    readFile(path.join(webRoot, 'index.html'), 'utf8'),
    readFile(path.join(webRoot, 'app.js'), 'utf8'),
  ]);

  const assetRefs = new Set();
  const re = /\.\/assets\/[a-zA-Z0-9._-]+/g;
  for (const match of html.matchAll(re)) assetRefs.add(match[0]);
  for (const match of js.matchAll(re)) assetRefs.add(match[0]);

  assert.ok(assetRefs.size >= 8, `expected at least 8 local assets, got ${assetRefs.size}`);

  for (const ref of assetRefs) {
    const filePath = path.join(webRoot, ref.replace(/^\.\//, ''));
    const info = await stat(filePath);
    assert.ok(info.isFile() && info.size > 0, `asset missing or empty: ${ref}`);
  }
});

test('apk-qr.svg is a valid SVG containing QR geometry', async () => {
  const svg = await readFile(path.join(webRoot, 'assets', 'apk-qr.svg'), 'utf8');
  assert.ok(svg.includes('<svg'), 'apk-qr.svg must contain <svg root');
  assert.ok(svg.includes('</svg>'), 'apk-qr.svg must close </svg>');
  assert.ok(
    svg.includes('<path') || svg.includes('<rect'),
    'apk-qr.svg must contain vector QR geometry',
  );
  assert.ok(svg.length > 500, `apk-qr.svg looks suspiciously small (${svg.length} bytes)`);
});

test('index.html exposes required semantic landmarks and interactive accessibility markup', async () => {
  const html = await readFile(path.join(webRoot, 'index.html'), 'utf8');
  for (const token of [
    '<header',
    '<nav',
    '<main',
    '<footer',
    '<h1',
    'role="tablist"',
    'aria-expanded=',
    'id="qr-modal"',
    'data-open-qr',
  ]) {
    assert.ok(html.includes(token), `missing expected markup: ${token}`);
  }
});
