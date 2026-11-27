import { defineConfig } from "@playwright/test";

export default defineConfig({
  testDir: ".",
  testMatch: "**/*.spec.js",
  timeout: 75000,
  expect: { timeout: 10000 },
  workers: 1,
  use: {
    browserName: "chromium",
    launchOptions: { executablePath: process.env.HELPDESK_CHROME_PATH },
  },
});
