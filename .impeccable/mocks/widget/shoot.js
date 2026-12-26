// Renders each widget mockup to PNG at 3x (iPhone Pro scale). Synthetic data only.
const { chromium } = require('playwright');
const path = require('path');
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 3, viewport: { width: 900, height: 900 } });
  for (const sheet of ['dark', 'light']) {
    await page.goto('file://' + path.join(__dirname, sheet + '.html'));
    await page.evaluate(() => document.fonts.ready);
    const wall = await page.$('.wall');
    await wall.screenshot({ path: path.join(__dirname, `sheet-${sheet}.png`) });
    for (const el of await page.$$('.widget')) {
      const id = await el.getAttribute('id');
      await el.screenshot({ path: path.join(__dirname, `${id}.png`), omitBackground: true });
    }
  }
  await browser.close();
})();
