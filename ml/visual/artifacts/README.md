# artifacts/

Trained heads, ONNX files and their manifests are written here by the
experiment scripts. Everything in this folder except this README and
top-level `*.json` summaries is git-ignored:

* model weights derived from FashionStylist (CC BY-NC 4.0) or Polyvore
  (academic, non-profit research only) must not be redistributed with the app
  without checking those terms;
* encoder weights are large and are downloaded from their pinned source.

Reproduce them with the commands in `../README.md`. Each run writes a
`head_config.json` with the SHA-256 of the saved head, so a file found here can
be matched to the report that describes it.
