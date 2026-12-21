# 🌸 Floating Garden

A cosy pixel-art game. You grow plants on a little island floating in the sky, sell them for coins, build your house, go fishing and listen to your own music while you play.

## 🌤️ About the game

At the start, your dad gives you a tiny patch of grass floating in the clouds and 20 coins. Your job is to turn it into the best island in the sky!

- 🌱 **Grow and sell.** Plant daisies, tomatoes, pumpkins, star flowers and more. Water them, pick them and sell them for coins.
- 🏠 **Build your dream house.** Start with a tent and keep upgrading until you have a mansion. Then fill it with furniture.
- 🗺️ **Explore new places.** Visit the **Village** for orders and shops, the **Pond** to go fishing, and the **Sky island** to grow rare magic seeds.
- 🎣 **Go fishing.** It's a timing game. Can you catch the super rare Rainbow fish?
- 🐔 **Keep animals.** Hens lay eggs and bees make honey every morning. There are also pets that follow you around, like a baby dragon!
- 🌙 **Day and night.** A day lasts 5 minutes. Sleep in your bed, and watered plants grow overnight.
- 🎵 **Play your music.** Listen to your songs, Spotify, YouTube or SoundCloud while you play. Plants grow faster while music is on!
- 🎨 **Pick a theme.** Choose from Cute, Night glow, Classic or Tuff.
- 🏆 **Find all 12 endings.** How you play changes the ending you get, and one of them is a secret.

## ▶️ Play right now (easiest)

**👉 [Play Floating Garden in your browser](https://seboarton-cmyk.github.io/floating-garden/)**

This works on any computer, phone or tablet. You don't need to download anything, and it always has the newest version.

> Your game saves inside your browser. If you clear your browser data or switch browsers, your save won't come with you.

---

## 💻 Download the game

### Mac

Melody Meadow is a real Mac app: it opens in its own window with its own icon in the Dock, no browser needed. It works on Apple silicon and Intel Macs (macOS 11 Big Sur or newer).

**Step 1: Download it**

1. Download **[Melody-Meadow-Mac.zip](https://github.com/seboarton-cmyk/floating-garden/raw/main/downloads/Melody-Meadow-Mac.zip)**.
2. Open your **Downloads** folder and double-click the zip. You get a folder with the **Melody Meadow** app and a *How to install* guide.

**Step 2: Put it in Applications**

1. Open a new Finder window and click **Applications** on the left.
2. Drag **Melody Meadow** into it.

**Step 3: Open it the first time**

1. Double-click **Melody Meadow** in Applications.
2. Your Mac says *"Apple could not verify Melody Meadow…"*. That's normal for games that aren't from the App Store. Click **Done**.
3. Open **System Settings** and click **Privacy & Security** on the left.
4. Scroll down to **Security**. Next to *"Melody Meadow was blocked…"*, click **Open Anyway**.
5. Type your Mac password (or use Touch ID), then click **Open Anyway** again.

You only do this once. After that it opens like any other app.

**Step 4 (optional): Keep it in the Dock**

While the game is open, right-click its icon in the Dock and choose **Options → Keep in Dock**.

Good to know:

- ✨ **It updates by itself.** When there's a new version, the app picks it up the next time you open it.
- 🎵 **Spotify:** the first time the game controls your Spotify app, your Mac asks *"Melody Meadow wants to control Spotify"*. Click **Allow**.
- 💾 Saves from the old **Floating Garden** app come with you, so you can delete the old app.

### Windows

1. Download **[Floating-Garden-Windows.zip](https://github.com/seboarton-cmyk/floating-garden/raw/main/downloads/Floating-Garden-Windows.zip)**.
2. Right-click the zip, choose **Extract All…**, then click **Extract**.
3. Open the **Floating Garden for Windows** folder and double-click **Start game.vbs**. The game opens in your browser.
4. To stop the game, just close the tab. (Or double-click **Stop game.vbs**.)

If Windows says *"Windows protected your PC"*, click **More info** and then **Run anyway**.

> The Windows version doesn't update by itself. Download the zip again to get new stuff. (Or just play in the browser, which is always up to date.)

---

## 🎮 How to play

| Do this | On a computer | On a phone |
|---|---|---|
| Walk | Arrow keys or **WASD** | Hold the arrow buttons |
| Plant, water, place things | Click, or **Space** | Tap **Use** |
| Pick plants, talk, fish, sleep | **E** | Tap **E** |
| Pick a tool | **1** to **5** | Tap the buttons at the top |
| Next seed | **Q** | Tap **Q** |
| Open the map | **T** | Tap **Map** |
| Play / pause music | **P** | |
| Next / back song | **N** / **B** | |
| Hide the music player | **M** | |

**Getting started:**
1. Open the **Seed shop** (press **1**), buy seeds and plant them.
2. **Water** them (press **2**). Plants only grow when they're watered.
3. When a plant sparkles, press **E** to pick it and sell it for coins.
4. Use your coins to grow your island, build a house and buy furniture.
5. Open the **Map** to visit the **Village** (orders, animals and a fishing shop), the **Pond** (fishing) and the **Sky island** (rare seeds).
6. Finish the mansion to see an ending. There are 12 endings to find!

💡 **Music bonus:** while a song is playing in the game, your plants grow faster and sell for more.

The game also has a **How to play** button with the full tutorial.

---

## 🎵 Music

Pick a tab in the music player under the game:

- **My songs:** click **+ Songs** or **+ Folder** to play music files from your computer.
- **Spotify:** type a song name and click **Find on Spotify**. It plays in your Spotify app, and free accounts work too.
- **YouTube:** paste a link to a song or a playlist.
- **SoundCloud:** paste a link to a song or a playlist.

---

## 🎨 Themes

Click **Theme** to switch between **Classic** (the default), **Cute**, **Night glow** and **Tuff**. Each one has its own farmer!

---

## 📁 What's in this repo

| File or folder | What it is |
| --- | --- |
| `game.html` | The whole game in one file. The Mac app downloads this to update itself. |
| `index.html` | A copy of `game.html`, so the website opens the game straight away. Keep the two the same. |
| `version.txt` | The game's version number. The Mac app checks this to see if there is an update. |
| `mac-app/` | Everything used to build the Mac app. |
| `downloads/` | The Mac and Windows zips linked above. |
| `docs/screenshots/` | Pictures of the game. |
| `.github/workflows/` | Builds and tests the Mac app automatically. |

> `game.html`, `index.html` and `version.txt` have to stay at the top of the repo, because the website and the Mac app's updates load them from there.

## ©️ Licence

Copyright (c) 2026 Meadowlight Games (GitHub user seboarton-cmyk, https://github.com/seboarton-cmyk). All rights reserved.

You're welcome to play Melody Meadow, but please don't copy, change, re-upload or reuse its code or art without asking first. See [LICENSE](LICENSE) for the details. Fonts, music services and other third-party parts stay under their own licences.
