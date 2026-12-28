# Kadr website

The assets-only Cloudflare Worker `kadr-site` serves [kadr.creatyvin.com](https://kadr.creatyvin.com/). Only the contents of `public/` are deployed. The editor demo draws an illustration in a browser canvas. It does not request screen, camera or microphone access.

English is the default at `/` and `/privacy/`. Russian lives at `/ru/` and `/ru/privacy/`. The language links open the corresponding page without JavaScript or browser language detection. Keep both versions in sync, including the demo messages on `#hint`.

Download links work without JavaScript. The browser checks the latest stable GitHub release for both platform packages and Kadr-update.json. Links always use the fixed creatyvin/Kadr repository. Update the fallback version in both `public/index.html` and `public/ru/index.html` for each release.

From this directory with an authorized Cloudflare profile, Node.js 24 and the official cf CLI:

```sh
npm install --no-save --package-lock=false cf@1.1.0
npx cf deploy public --dry-run
npx cf deploy public
```

Check both home pages, privacy pages and language links over HTTPS after deployment. The older GitHub Pages URLs remain available for previously distributed apps.
