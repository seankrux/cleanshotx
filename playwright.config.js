export default {
  testDir: "tests",
  use: {
    baseURL: "http://127.0.0.1:4173",
    launchOptions: { args: ["--use-fake-ui-for-media-stream", "--auto-select-desktop-capture-source=Entire screen", "--use-fake-device-for-media-stream"] },
  },
  webServer: { command: "python3 -m http.server 4173 --bind 127.0.0.1", url: "http://127.0.0.1:4173", reuseExistingServer: true },
};
