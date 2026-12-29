# Track Sales, the web portal

Angular portal for managers and administrators. Node 22.22 or newer.

```sh
npm ci
npm start        # http://localhost:4200, with the API expected on http://localhost:8000
npm test
npm run build
```

## Layout

| Path | Contents |
|---|---|
| `src/app/pages/` | One file per screen |
| `src/app/shell.ts` | Sidebar, a drawer on narrow screens |
| `src/app/shared/` | Page header, tabs, filters, pager, export buttons, maps, icons |
| `src/styles.css` | Colours and sizes as variables, and the looks pages share: tables, filters, badges, totals |
| `src/app/core/track.ts` | Playback: gaps, position at a moment, jumping over gaps |
| `src/app/core/auth.ts` | Development sign-in; replace it with the chosen identity provider |
| `nginx.conf` | Serves the build and forwards `/api` |

The font, Inter, is part of the build, so browsers load nothing from a font service.

Access limits are enforced by the API. Hiding something here is not a protection.
Dates and times are shown in the organisation's timezone (`ORG_TIMEZONE`), not the browser's.
