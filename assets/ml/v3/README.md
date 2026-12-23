# Smart Generate v3 model files

Only `visual_model_manifest.json` is committed here. The model files are kept
out of git, because this repository is public, the head was trained on Polyvore
(research-only terms) and the encoder is 45 MB:

| File | Bytes | SHA-256 |
|---|---:|---|
| `encoder_tinyclip-vit40m32-laion400m.int8.onnx` | 45,069,026 | `8c9b788d5872102e68fd41af56b99e3472ab6d4a178abba38543db70e3c741fd` |
| `head_pairwise_v3.onnx` | 1,338,316 | `6d868c87c595084c3d16620f1a1649cd31655c380de4bbe51a57390068885114` |

To install them, run this from the project root:

```
dart run tool/install_v3_models.dart <folder with the exported files>
```

For example, the folder could be `../Wardrobe-visual/ml/visual/artifacts/onnx/v3`.

The script checks each file's size and SHA-256 against the manifest before it
copies anything. It writes only these two files. If the files are missing, the
app keeps using Smart Generate v2.
