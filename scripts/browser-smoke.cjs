// Exercise only the public web UI, using a new Chromium profile.
const { chromium } = require('playwright');

async function run() {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 960 } });
    page.on('pageerror', error => console.error(error.message));
    try {
      await page.goto('http://127.0.0.1:7860/', { waitUntil: 'domcontentloaded' });
      const input = page.getByPlaceholder('Start a conversation', { exact: true });
      const prompt = 'What is three plus five? Reply with just the number.';
      const reply = page.locator('.chat-bubble--agent .chat-markdown')
        .filter({ hasText: /^\s*(8|eight)[.!]?\s*$/i });
      await input.fill(prompt, { timeout: 90000 });
      if (await reply.count()) throw new Error('Unexpected pre-existing answer');
      await input.press('Enter');
      await page.locator('.chat-bubble--user').filter({ hasText: prompt })
        .first().waitFor({ state: 'visible' });
      console.log('Question visible in user bubble:', prompt);
      await reply.first().waitFor({ state: 'visible', timeout: 180000 });
      console.log('Visible Agent answer:', await reply.first().innerText());
      await page.screenshot({ path: '/results/conversation.png' });
    } catch (error) {
      console.error((await page.locator('body').innerText()).slice(-2000));
      await page.screenshot({ path: '/results/failure.png' });
      throw error;
    }
  } finally {
    await browser.close();
  }
}

run().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
