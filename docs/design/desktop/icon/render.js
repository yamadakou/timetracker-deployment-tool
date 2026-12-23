// アプリのアイコン（TTDeployTool_icon.svg）から、MSIX の画像・exe と通知領域の .ico・左のメニューの印を作る（2026-12-23）。
// node docs/design/desktop/icon/render.js（リポジトリのルートで）
// 横長の画像は、真ん中にアイコンを置き、まわりは透明。.ico は PNG を詰めた 16〜256 ピクセル（前の .ico と同じ形式）
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');
const root = path.join(__dirname, '..', '..', '..', '..');
const svgPath = path.join(__dirname, 'TTDeployTool_icon.svg');
const svg = fs.readFileSync(svgPath).toString('base64');
const images = path.join(root, 'src', 'TTDeployTool.Controller.Desktop.Blazor.Package', 'Images');
const msix = [
  ['Square44x44Logo.png', 44, 44, 44],
  ['StoreLogo.png', 50, 50, 50],
  ['Square150x150Logo.png', 150, 150, 150],
  ['Wide310x150Logo.png', 310, 150, 150],
  ['SplashScreen.png', 620, 300, 300],
];
const icoSizes = [16, 24, 32, 48, 64, 128, 256];
const icoTargets = [
  path.join(__dirname, 'TTDeployTool.ico'),
  path.join(root, 'src', 'TTDeployTool.Controller.Desktop.Blazor.Wpf', 'Assets', 'TTDeployTool.ico'),
];

function ico(pngs) {
  const header = Buffer.alloc(6 + 16 * pngs.length);
  header.writeUInt16LE(0, 0);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(pngs.length, 4);
  let offset = header.length;
  pngs.forEach(([size, png], i) => {
    const e = 6 + 16 * i;
    header.writeUInt8(size >= 256 ? 0 : size, e);
    header.writeUInt8(size >= 256 ? 0 : size, e + 1);
    header.writeUInt16LE(1, e + 4);
    header.writeUInt16LE(32, e + 6);
    header.writeUInt32LE(png.length, e + 8);
    header.writeUInt32LE(offset, e + 12);
    offset += png.length;
  });
  return Buffer.concat([header, ...pngs.map(([, png]) => png)]);
}

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 1 });
  const shot = async (w, h, size) => {
    await page.setViewportSize({ width: w, height: h });
    await page.setContent(`<html><body style="margin:0;background:transparent;display:flex;align-items:center;justify-content:center;width:${w}px;height:${h}px">` +
      `<img src="data:image/svg+xml;base64,${svg}" width="${size}" height="${size}"></body></html>`);
    await page.waitForFunction(() => document.images[0].complete);
    return page.screenshot({ omitBackground: true });
  };
  for (const [name, w, h, size] of msix) {
    fs.writeFileSync(path.join(images, name), await shot(w, h, size));
  }
  const pngs = [];
  for (const size of icoSizes) {
    pngs.push([size, await shot(size, size, size)]);
  }
  for (const target of icoTargets) {
    fs.writeFileSync(target, ico(pngs));
  }
  await browser.close();
  fs.copyFileSync(svgPath, path.join(root, 'src', 'TTDeployTool.Controller.Desktop.Blazor', 'wwwroot', 'icon.svg'));
})();
