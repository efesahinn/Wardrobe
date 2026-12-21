# Blockers and how to run the real visual experiment

## Exact blockers

1. **Polyvore cannot be reached from the environment that built this branch.**
   There is no Hugging Face login there, and its network proxy refuses
   `huggingface.co` (HTTP 403). The access granted to the project owner's
   Hugging Face account does not carry over, and a token must not be pasted
   into chat or committed. So no Polyvore number exists yet.
2. **No GPU** in that environment (2 CPU cores). This is not a hard blocker:
   the encoder is frozen, so a CPU can embed the disjoint split in hours, and a
   laptop GPU in minutes.
3. **FashionStylist has no public images**, so the only real outfit-label
   experiment possible there is the text proxy.
4. **EVALUATION3 / O4U** are behind SharePoint links (and sometimes a
   password by email); not downloaded.
5. **FashionCLIP / OpenCLIP LAION-2B** weights are on Hugging Face, so they
   were not tested; TinyCLIP (GitHub releases) was.

## Secure local authentication (on your own computer)

1. On huggingface.co, create a **fine-grained, read-only** access token
   (Settings → Access Tokens). Give it access to public gated repositories only.
2. In your own terminal, run `hf auth login` (older versions:
   `huggingface-cli login`) and paste the token **there**. It is stored in your
   user profile, outside the repository.
   Alternative for one shell session only (PowerShell 7+): `$env:HF_TOKEN = Read-Host -MaskInput`; close the shell afterwards.
3. Never put the token in chat, a notebook output, a `.env` file inside the
   repository, a config file or a commit. `ml/visual/.gitignore` blocks `.env`
   and `*token*` files, and a test fails if a token-like string appears in the
   tracked sources.
4. Check: `python -m visualml.hf_access check` prints only whether a token is
   present and whether the dataset is reachable, never the token itself.
5. Revoke the token when the project ends.

## Commands (Windows PowerShell, from `ml/visual`)

```powershell
python -m venv .venv; .venv\Scripts\Activate.ps1
pip install -r requirements.txt
$env:PYTHONPATH = "src"
python -m pytest -q                                   # synthetic tests, < 1 min
python -m visualml.env_report                         # CPU / GPU / disk
python -m visualml.hf_access check
python -m visualml.hf_access download --part metadata --part disjoint_questions --yes   # 142 MB
python -m visualml.audit                              # structure audit, no images yet
python -m visualml.hf_access download --part disjoint_images --yes                      # 1.48 GB
python -m visualml.audit --images                     # full 12-item audit + contact sheet
python -m visualml.polyvore_experiment --task app_shape --max-train-outfits 3000 --max-eval-outfits 1000
python -m visualml.polyvore_experiment --task both --yes                                # full disjoint run
```

Results land in `reports/results/`; caches, data and weights stay in
git-ignored folders. Commit only the JSON results and updated reports.

The first download prints the dataset revision; write it into
`configs/visual.json` → `polyvore.revision` so later runs use the same files.

## Alternatives if a local run is not possible

* **Kaggle or Google Colab notebook**: store the token as a notebook secret
  (never printed), clone this branch, run the same commands. A free GPU makes
  the embedding step a few minutes.
* **Allow `huggingface.co` for this Claude workspace** (claude.ai Settings →
  Capabilities on an individual plan, or the organisation admin on Team or
  Enterprise). Even then, a token would have to reach the workspace without
  passing through chat, which is not possible today, so the local or notebook
  route is the one to use.

## After the Polyvore run

1. Read `results/polyvore_audit_disjoint.json`; update `dataset_audit.md` with
   the counts (unique outfits, items, menswear share, duplicates, leakage).
2. Compare head vs metadata baseline vs fusion on the app-shape test; check
   the controls and the keyword-menswear subset.
3. If the pass bars in `configs/visual.json` are met, collect about 300 of your
   own photographed looks (with consent) as the final test, and only then plan
   the Flutter integration described in `integration_contract.md`.
4. If they are not met, report it plainly; Smart Generate v2 stays as is.
