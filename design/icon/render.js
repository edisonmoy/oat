const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
// Regenerate with: node design/icon/render.js (needs Playwright's Chromium).
const assets = path.join(__dirname, '../../Sources/Oat/Assets.xcassets');
const glyph = fs.readFileSync(__dirname + '/glyph.svg', 'utf8');
const icon = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
 <defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#FBF3E4"/><stop offset="1" stop-color="#EEDCBD"/></linearGradient>
  <filter id="sh" x="-10%" y="-10%" width="120%" height="130%"><feDropShadow dx="0" dy="14" stdDeviation="16" flood-opacity="0.28"/></filter></defs>
 <rect x="100" y="100" width="824" height="824" rx="185" fill="url(#bg)" filter="url(#sh)"/>
 <g fill="#5A3A1E" stroke="#5A3A1E">${glyph}</g></svg>`;
const bar = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="190 150 640 720"><g fill="#000" stroke="#000">${glyph.replace('stroke-width="30"','stroke-width="44"')}</g></svg>`;
fs.writeFileSync(__dirname + '/icon.svg', icon);
fs.writeFileSync(__dirname + '/bar.svg', bar);
(async () => {
  const b = await chromium.launch(); const p = await b.newPage();
  const shot = async (svg, w, h, out) => {
    await p.setViewportSize({ width: w, height: h });
    await p.setContent(`<html><body style="margin:0;background:transparent">${svg.replace('<svg ', `<svg width="${w}" height="${h}" `)}</body></html>`);
    await p.screenshot({ path: out, omitBackground: true });
  };
  const app = (name) => `${assets}/AppIcon.appiconset/${name}`;
  for (const s of [16, 32, 128, 256, 512]) {
    await shot(icon, s, s, app(`icon_${s}x${s}.png`));
    await shot(icon, s * 2, s * 2, app(`icon_${s}x${s}@2x.png`));
  }
  const menu = (name) => `${assets}/MenuBarIcon.imageset/${name}`;
  await shot(bar, 16, 18, menu('menubar.png'));
  await shot(bar, 32, 36, menu('menubar@2x.png'));
  await shot(bar, 48, 54, menu('menubar@3x.png'));
  await b.close();
})();
