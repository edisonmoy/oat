// Renders the app icon sizes from glyph.svg / glyph-bold.svg (run glyph.py
// first). Needs Playwright's Chromium: node design/icon/render.js
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const assets = process.argv[2] || path.join(__dirname, '../../Sources/Oat/Assets.xcassets');
const glyph = (name) => fs.readFileSync(path.join(__dirname, name), 'utf8');
const icon = (g) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
 <defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#FBF3E4"/><stop offset="1" stop-color="#EEDCBD"/></linearGradient>
  <filter id="sh" x="-10%" y="-10%" width="120%" height="130%"><feDropShadow dx="0" dy="14" stdDeviation="16" flood-opacity="0.28"/></filter></defs>
 <rect x="100" y="100" width="824" height="824" rx="185" fill="url(#bg)" filter="url(#sh)"/>
 <g fill="#5A3A1E">${g}</g></svg>`;
const regular = icon(glyph('glyph.svg'));
const bold = icon(glyph('glyph-bold.svg'));
fs.writeFileSync(path.join(__dirname, 'icon.svg'), regular);
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  const shot = async (svg, size, out) => {
    await page.setViewportSize({ width: size, height: size });
    await page.setContent(`<html><body style="margin:0;background:transparent">${svg.replace('<svg ', `<svg width="${size}" height="${size}" `)}</body></html>`);
    await page.screenshot({ path: out, omitBackground: true });
  };
  for (const s of [16, 32, 128, 256, 512]) {
    for (const [scale, suffix] of [[1, ''], [2, '@2x']]) {
      const px = s * scale;
      await shot(px <= 64 ? bold : regular, px, path.join(assets, `AppIcon.appiconset/icon_${s}x${s}${suffix}.png`));
    }
  }
  await browser.close();
})();
