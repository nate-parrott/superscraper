# tsvb/post-peek: Read one X post and leave. Chrome extension that opens x.com post links in a popup, no cookies sent to X.

## Repository files navigation

![Post Peek - read one X post and leave. A Chrome extension that opens post links in a popup, not the full site.](https://github.com/tsvb/post-peek/raw/main/media/banner.png)

![Chrome Web Store](https://camo.githubusercontent.com/3e37efeb6d55085015641d412727534a82fbaf7219f49c818043373c4b7446fd/68747470733a2f2f696d672e736869656c64732e696f2f6368726f6d652d7765622d73746f72652f762f6e6b6a6a67626b666461656d626a66616e64686c6766696a68626967626c6e6e3f7374796c653d666c61742d73717561726526636f6c6f723d316439626630266c6162656c3d6368726f6d6525323077656225323073746f7265)

![MIT license](https://camo.githubusercontent.com/797864412de18e4d6a99c3de2835140c51fb6acc66d571ccf34ce7d3e00004a8/68747470733a2f2f696d672e736869656c64732e696f2f62616467652f6c6963656e73652d4d49542d3164396266303f7374796c653d666c61742d737175617265)

![Manifest V3](https://camo.githubusercontent.com/7707271fb8edf0a95a36477053eb3fc7017b7fadf0b329a775eea1f83a758de8/68747470733a2f2f696d672e736869656c64732e696f2f62616467652f4368726f6d652d4d616e696665737425323056332d3164396266303f7374796c653d666c61742d737175617265)

![No tracking](https://camo.githubusercontent.com/8e5d6709fa42cff22cba411bc5b5867d81b18d14aec994e847e35213620e0d24/68747470733a2f2f696d672e736869656c64732e696f2f62616467652f747261636b696e672d6e6f6e652d3164396266303f7374796c653d666c61742d737175617265)

**Read one X post and leave.**
 A Chrome (Manifest V3) extension that opens x.com and twitter.com post links in a popup instead of sending you to the full site.

![Add to Chrome](https://camo.githubusercontent.com/03636d987359c6ec6f2fd90907539ac3be4dd0a111175a8c8fbbb3d21f0c6c7a/68747470733a2f2f696d672e736869656c64732e696f2f62616467652f416464253230746f2532304368726f6d652d3164396266303f7374796c653d666f722d7468652d6261646765266c6f676f3d676f6f676c656368726f6d65266c6f676f436f6c6f723d7768697465)

| ![An article with two x.com links, each followed by a small blue dot.](https://github.com/tsvb/post-peek/raw/main/media/shot-links.png) | ![The same article with the post open in a popup over the page, showing text, a photo, the date, and an Open on X button.](https://github.com/tsvb/post-peek/raw/main/media/shot-popup.png) |
| --- | --- |
| **A blue dot marks a link Post Peek can open.** | **Click it and the post opens in place. Esc closes it.** |

Post Peek is an independent, open-source project inspired by [Litterbox](https://andadinosaur.com/launch-litterbox), the Safari extension by Zhenyi Tan (And a Dinosaur). If you use Safari, use Litterbox itself - it came first, it is free, and it is the better fit there. See [Credit](https://github.com/tsvb/post-peek#credit).

## Features

- Opens post links in a popup so you can read just that post and close it.
- Marks openable links with a small blue dot.
- Renders text, photos, video, link cards, quoted posts, and reply context.
- Fetches posts from X's public syndication endpoint, the one behind X's own embedded posts.
- Never sends cookies or a Referer to X: posts and media are fetched anonymously, so X cannot tie a peek to your account or learn which site you were reading. No account needed.
- Never scans the page or touches its links. The dot is pure CSS; only the clicked link is inspected.
- Nothing for websites to probe: no web-accessible resources, and with dots turned off nothing whatsoever is written to the page.
- Settings stay on your device (`chrome.storage.local`, never synced).
- No data collection. See [PRIVACY.md](https://github.com/tsvb/post-peek/blob/main/PRIVACY.md).

## Install

[**Add to Chrome from the Chrome Web Store**](https://chromewebstore.google.com/detail/nkjjgbkfdaembjfandhlgfijhbigblnn) \- the reviewed build, kept up to date by Chrome.

### From source

1. Open `chrome://extensions`, enable **Developer mode**, click **Load unpacked**, and pick this folder.
2. Serve this folder over HTTP and open the test page, for example:

   ```
   python -m http.server 8000
   ```

   then visit `http://localhost:8000/test.html`. The extension deliberately does not run on `file://` pages.

## Usage

- Click a post link to peek. Ctrl/Cmd-, Shift-, Alt- or middle-click opens the link normally.
- Esc or clicking the backdrop closes the popup. Quoted posts and "Replying to" open in the same popup.
- Toolbar button: toggle peeking, the dot marker, and the popup theme.

## Building for the Chrome Web Store

```
npm run build
```

This writes `dist/post-peek-<version>.zip` containing only the runtime files (`manifest.json`, `src/`, `options/`, `icons/`) - the banner and store art are not packaged. To regenerate artwork: `npm run icons` for the extension icons, `npm run media` for the banner and screenshots above. Both need Chrome; set `CHROME` if it is not on the default Windows path.

## Releasing

1. Move the `Unreleased` notes in [CHANGELOG.md](https://github.com/tsvb/post-peek/blob/main/CHANGELOG.md) under the new version.
2. Bump `version` in `manifest.json` and `package.json`, then commit.
3. Tag and push: `git tag v1.2.3 && git push origin v1.2.3`.

The [release workflow](https://github.com/tsvb/post-peek/blob/main/.github/workflows/release.yml) checks that the tag matches the manifest version, builds the zip, and attaches it to a GitHub release. Upload that same zip to the Chrome Web Store.

## Layout

- `manifest.json` \- MV3 manifest.
- `src/background.js` \- service worker; fetches posts from `cdn.syndication.twimg.com` and proxies images when a page's CSP blocks `twimg.com`.
- `src/content.js` \- intercepts clicks on post links and renders the popup inside a closed Shadow DOM.
- `src/content.css` \- dot marker, matched purely on the link's `href`.
- `src/popup-css.js` \- popup stylesheet embedded as a string (so nothing is web-accessible).
- `options/` \- settings page (also the toolbar popup).
- `scripts/` \- icon generator, README artwork renderer, and zip builder.
- `test/` \- dependency-free tests for the packaging and privacy invariants (`npm test`).
- `test.html` \- page of links for checking dots and peeking by hand in the browser.
- `media/` \- banner and the cropped screenshots used above; regenerate with `npm run media`.
- `store/` \- Chrome Web Store listing copy, screenshots, and promo tiles.

## Credit

Post Peek exists because of **Litterbox**, a Safari extension for iPhone, iPad, and Mac by Zhenyi Tan, who publishes as And a Dinosaur:

- Launch post: [Launch: Litterbox](https://andadinosaur.com/launch-litterbox), 5 September 2026
- App Store, free: [Litterbox - Post Peeker](https://apps.apple.com/us/app/litterbox-post-peeker/id6805719216)
- Developer: [And a Dinosaur](https://andadinosaur.com/)

Litterbox got there first with essentially every idea this extension is built on: open a linked x.com post in a popup instead of going to the site; mark the links it can handle so you know before you click; fetch the post through the same API X uses for its own website embeds, so no cookies are sent; and leave a link out to X for when you do want the full thread. Post Peek's blue dot is Litterbox's marker in another shape, and the name "Post Peek" is a clip of Litterbox's own listing name, "Litterbox - Post Peeker".

Some of the words are theirs as well. "Read one X post and leave" is a compression of how Litterbox describes itself on the App Store - "opens x.com links in a popup so you can read the one post and leave."

Post Peek is a separate Chrome implementation of that idea, written from scratch. Litterbox is closed source, so no Litterbox code or artwork is used here. Post Peek is not affiliated with, endorsed by, or supported by Zhenyi Tan, And a Dinosaur, or X Corp, so anything wrong with this extension is not theirs to answer for - report it on [this repository's issues](https://github.com/tsvb/post-peek/issues).

## License
