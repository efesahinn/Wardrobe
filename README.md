# Wardrobe+

Wardrobe+ is a **Flutter and Dart** mobile wardrobe assistant for the **SE380 Mobile Application Development course**.

Users photograph or select clothing items and add them to a digital wardrobe. The app checks basic image quality and supports browsing, filtering, editing, and deleting garments. SQLite stores clothing records and managed files hold the photos on the device. Size is entered manually and validated by category.

Home shows weather, today's local calendar schedule, and two curated inspiration looks from bundled assets. Outfit generation happens in Outfits, which separates Smart Generate (local, no prompt) from the prompt-based AI Stylist; both share the same result cards and actions. The Wardrobe tab shows live category counts, the four most recently added items by default, and a photo grid with All Items and category filters.

Optional live analysis uses a Cloudflare Worker to request metadata suggestions from Gemini after explicit upload consent. Users can confirm or correct suggestions, or continue with manual entry. A default build runs in manual mode. Live analysis requires the Worker URL and demo token at build time.

## Planned MVP capabilities

- User authentication
- Weather and occasion/destination input
- Multiple daily AI outfit recommendations
- Smart Quick Swap for a selected outfit item while the rest of the outfit stays fixed

Outfits provides local rule-based recommendations for four occasions, with ranked same-category Smart Quick Swap alternatives from owned clothing. With explicit consent and a configured Worker, AI Stylist can suggest up to three owned-item outfits from a natural-language request; invalid or unavailable AI results fall back to local rules. Users can save favorites by occasion and record the final edited outfit with “I Wore This.” SQLite stores both across restarts; duplicate same-day wear records are ignored. Wear History groups records by date. Profile's Wardrobe Insights shows weekly or monthly garment wears, wardrobe utilization, most worn and never worn garments from saved wear history. Deleted clothing remains named in past outfit records. The Profile screen saves a local display name. Saved style preferences remain readable for compatibility, while occasion selection stays in Outfits.

## Documentation

See the full [Project Proposal](docs/PROJECT_PROPOSAL.md) for requirements, user flow, architecture candidates, feasibility, milestones, risks, deliverables, and evaluation criteria. A formatted [PDF version](docs/Wardrobe_Plus_Project_Proposal.pdf) is also available for submission and download.

See [Architecture](docs/ARCHITECTURE.md) for the current app structure, local storage, navigation, and tests. See [Live Clothing Analysis](docs/LIVE_CLOTHING_ANALYSIS.md) for the Worker setup, privacy boundary, and Flutter configuration.

For teammates setting up the presentation build on a second Windows PC, follow the [**Turkish v5 setup guide (Android + ONNX models)**](docs/TEAMMATE_SETUP_V5_TR.md). The ONNX model files are not included in Git and require separately authorized transfer.

## Run locally

Run these commands from the project root with Flutter installed.

```sh
flutter pub get
flutter run
```
