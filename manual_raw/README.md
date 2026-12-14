# Manual university logos

Place approved source logos here and reference them with `manual_logo` in
`data/ug_institutions.json`. The fetch script reads these files first and never
modifies the raw originals. It normalizes a copy into
`public/logos/universities/<slug>.png`.

SEETA University is included as the example override. Its official branding
page offers a PNG logo download:
https://www.su.ac.ug/information/branding-identity

The current override filename is `seeta-university.png`. To replace it, download
the official asset from:
https://www.su.ac.ug/brand-logos/1/download

Do not add third-party logos unless their reuse is permitted. If a local file is
missing or invalid, the pipeline continues to Wikipedia and then the domain
favicon fallback.