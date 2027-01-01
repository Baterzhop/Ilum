# Third-party materials and dependencies

The MIT license in `LICENSE` applies to the original Ilum software and documentation that the project is entitled to license. It does not grant rights to separately governed third-party software, model weights, publications, standards, trademarks, or other materials.

- **SQLite:** Ilum links the platform/system SQLite library via its `CSQLite` module map and header shim. The core SQLite source is dedicated to the public domain; see [SQLite copyright](https://www.sqlite.org/copyright.html). Ilum does not vendor SQLite's source. Separately distributed extensions may have other terms.
- **Apple and Swift platform frameworks:** AppKit, Foundation, PDFKit, SwiftUI, XCTest and the Swift toolchain are used through platform APIs; their own terms apply. No Apple SDK or Swift toolchain source is redistributed in this repository.
- **Model servers and weights:** Ilum connects to independently installed Ollama-compatible or OpenAI-compatible servers. The server software, models, and model-generated material are not bundled or covered by Ilum's license; check their applicable terms independently.
- **Surveying reference:** `GeodesyReferenceData.swift` and [the scope documentation](Docs/GEODESY_NRW.md) contain curated summaries, source editions, links and bibliographic metadata. The linked laws, administrative provisions, GIS services, and third-party publications are not included under Ilum's MIT license. Keep source attribution and check the applicable source terms. In particular, DIN references contain bibliographic metadata, not copies of DIN standard texts or tolerance tables; see [DIN copyright guidance](https://www.din.de/en/about-standards/standards-and-the-law/standards-and-copyright).
- **User-supplied documents and data:** Ilum's license does not grant any rights in documents, data, or model content a user imports or accesses.

If a contribution includes third-party material, identify its origin and applicable license before merging it.
