# Easy setup guide

This puts your Arbitrack profit numbers on your iPhone's Home Screen. It takes about 10 minutes. You only need your iPhone.

## What you need

- An iPhone (iOS 17 or newer)
- Your Arbitrack login
- A certificate from [muacert.com](https://muacert.com) (about $4). This is what lets you install apps that aren't in the App Store.
- The **KSign** app (muacert shows you how to get it)

## Step 1: Get the app file

On your iPhone, open this link in Safari and tap **PNLWidget.ipa** to download it:
https://github.com/04mm/pnl-widget/releases/latest

## Step 2: Install it with KSign

1. Open **KSign** and add your muacert certificate (follow muacert's instructions).
2. Import the **PNLWidget.ipa** file you downloaded.
3. Tap it, then tap **Sign** and **Install**.
4. If you see a setting about removing "plugins" or "extensions", make sure it's **off**. The widget needs it.

## Step 3: Turn on Developer Mode

1. Open **Settings → Privacy & Security → Developer Mode**.
2. Turn it **on**. Your iPhone will restart.
3. After it restarts, tap **Turn On** when asked.

Don't see Developer Mode? Try opening the PNL app once, then check again.

## Step 4: Sign in

1. Open the **PNL Widget** app.
2. Tap **Sign in with Arbitrack** and log in like normal.
3. Tap **Allow**. You'll see your numbers in the app.

## Step 5: Add the widget

1. Go to your Home Screen and **press and hold** an empty spot until the apps wiggle.
2. Tap **+** (or **Edit → Add Widget**) at the top.
3. Search for **PNL**, pick a size, and tap **Add Widget**.

Done! The widget updates on its own every 15 minutes or so.

## Tips

- **Today vs. month:** in the app, tap **Today**, **This Month** or **Last Month** at the top. The widget shows whichever you picked.
- **Past months:** in the app, tap **Past months** to see the last 12 months.
- **Widget says "Open the app to sign in"?** Open the app once, wait for your numbers to load, then check the widget again.
- **Something's wrong?** In the app, tap the **gear** icon → **Copy debug report**, and send it to whoever set this up for you.
