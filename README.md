# Wardrobe+

Wardrobe+ is a **Flutter and Dart** mobile wardrobe assistant for the **SE380 Mobile Application Development course**.

Users photograph or select clothing items and add them to a digital wardrobe. The app checks basic image quality and supports browsing, filtering, editing, and deleting garments. SQLite stores clothing records and managed files hold the photos on the device. Size is entered manually and validated by category.

Home shows the wardrobe total, counts by category, and the four most recently added garments. It links to the add form, garment details, and the Wardrobe tab. Home and Wardrobe refresh together after changes.

Optional live analysis uses a Cloudflare Worker to request metadata suggestions from Gemini after explicit upload consent. Users can confirm or correct suggestions, or continue with manual entry. A default build runs in manual mode. Live analysis requires the Worker URL and demo token at build time.

## Planned MVP capabilities

- User authentication
- Weather and occasion/destination input
- Multiple daily AI outfit recommendations
- Smart Quick Swap for a selected outfit item while the rest of the outfit stays fixed
- “I Wore This” logging of the final edited outfit
- Favorite outfits organized under categories such as Casual, Business, Formal, and Sport

Outfits, Profile, Favorites, and Wear History currently show placeholder screens. Advanced analytics and optional calendar integration are planned for a later phase.

## Documentation

See the full [Project Proposal](docs/PROJECT_PROPOSAL.md) for requirements, user flow, architecture candidates, feasibility, milestones, risks, deliverables, and evaluation criteria. A formatted [PDF version](docs/Wardrobe_Plus_Project_Proposal.pdf) is also available for submission and download.

See [Architecture](docs/ARCHITECTURE.md) for the current app structure, local storage, navigation, and tests. See [Live Clothing Analysis](docs/LIVE_CLOTHING_ANALYSIS.md) for the Worker setup, privacy boundary, and Flutter configuration.

## Run locally

Run these commands from the project root with Flutter installed.

```sh
flutter pub get
flutter run
```
