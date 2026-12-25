#!/usr/bin/env python3
"""Stage the reviewed public Atlas collection outside the repository."""
import argparse
import hashlib
import json
from pathlib import Path

# Only these exact GPX sources are approved for this collection. Keep the
# original eight slugs stable for bookmarks and older clients.
COURSES = [
    ('galibier', 'Col du Galibier', 'France', 'bd5dcb63f19ca57a7171539519dce0680d008cb17c22e798b1ee8463166608ed'),
    ('izoard', 'Col d’Izoard', 'France', '8e9cbd0fae338fc969c4451f0e293cc719e6edca76b3079b420b80e6f9f17b67'),
    ('giau', 'Passo Giau', 'Italy', '795c0ca3cc1a739b0e3dd08252ca7bb31b43285ce89cf520b476fa17f770e478'),
    ('gavia', 'Passo di Gavia', 'Italy', 'b36e71d06eb8c7c7a599ba716ae5c41763f8592a036f1177c1bbb8622b961861'),
    ('formentor', 'Cap de Formentor', 'Spain', '0ccc91529dd4c91936d00f86fd7b6c73fb4dbd19d60d047ac58ff12345cce7dc'),
    ('lemmon', 'Mount Lemmon · Catalina Highway', 'United States', '8e1d2aa9fd40b6c1a5c15e3098e2d9981c348b2cf449334df121605cb9d0db1d'),
    ('franschhoek', 'Franschhoek Pass', 'South Africa', '6191744ba0eedd55ba437ab0067e6fb58ab949427b09fd38d3baf17d4370e2d9'),
    ('fuji', 'Mount Fuji · Subaru Line', 'Japan', '32dfcab7ed0dcf33bdd9b74952770eaa1e9258861bb1cec1a6cd3f52e2b67104'),
    ('alpe-d-huez', 'Alpe d’Huez', 'France', '02f2d5a41b92c6d0077f372665dbf0ee7bd40c972f07c9d8c85b0925c70a113b'),
    ('ventoux', 'Mont Ventoux', 'France', '3338b606f5f2eb2046ed390ec9173ba9b02a651f6624710ec9950cd63c01e089'),
    ('tourmalet', 'Col du Tourmalet', 'France', '2c2b3b3b2c917714613b8431e03c9e520b21407c4246ec5f0fa4b96680b50b58'),
    ('stelvio', 'Passo dello Stelvio', 'Italy', '6a6e458cc8d5fd5035a4e1b662c7be87c5c3ee497630f8555cf4791dc3ac9919'),
    ('sa-calobra', 'Sa Calobra', 'Spain', '5d6d8cb4926396cbbc618561a913fd0a4c23c184c1b39ffd1226c0d07ceb3787'),
    ('carrilet-ii', 'Girona · Carrilet II', 'Spain', '9bbe422d6d674ccb7da14c7c8105eb06321a8dc97a4d63b8f56647759f403031'),
    ('nordschleife', 'Nürburgring · Nordschleife', 'Germany', '511e7f6454147f2dda7e2361ac28342eddc111a6d84aa82391eae3fc352b545f'),
    ('laguna-seca', 'Laguna Seca', 'United States', '68e92738b2c78fad00483820e52c4317a64a6f1809ef51deff6d2ddc3e2d7b5b'),
    ('central-park', 'Central Park', 'United States', '6e270dc6cdc939d88d48e63b074974d1de9263a88088edfc81945b282492b652'),
    ('deichrundfahrt', 'Hamburg · Deichrundfahrt', 'Germany', '37e92a444c4484be042ea2500dfa3fad06e9b3cf56d76ec6a7778d3cc26211dc'),
    ('chapmans-peak', 'Chapman’s Peak', 'South Africa', '061aac8280c833cd7db9c65237ec142c8a332d0f7e3b74f5b76cea8e0b3b304b'),
    ('willunga-hill', 'Willunga Hill', 'Australia', '458808f9dbea6b85c1df0794bb48318fd365fa105aaa7ab0ee39abdeea169e0b'),
    ('kawaguchi', 'Lake Kawaguchi', 'Japan', '310d9be5660daa5861de5c6477fda7793d82459727adceaf6650571f188df8fd'),
    ('vista-chinesa', 'Vista Chinesa', 'Brazil', '51676368d77d585d3366515293e5e395d7a28b077657a056b834d54511a22451'),
    ('kommetjie-long-beach', 'Kommetjie · Long Beach', 'South Africa', '68461b528b48da1abaf905a206e9a6c5429876d3c4a006a53eb18a2c0bae926d'),
    ('kommetjie-misty-cliffs', 'Kommetjie · Misty Cliffs', 'South Africa', 'a0d350893a11c078e0e107afe74616f03a7ca17023299da13c0e8471918dbcf8'),
    ('kommetjie-cape-peninsula', 'Kommetjie · Cape Peninsula', 'South Africa', '0a067122a3cd776022afd1e89f9467f9aab5ec70c163baf240016f7979138068'),
    ('kommetjie-red-hill', 'Kommetjie · Red Hill', 'South Africa', 'c517313378535762ee6b71c8976da6524766a80f9d551c5d8846781e6623db4a'),
    ('chapmans-peak-kommetjie', 'Chapman’s Peak to Kommetjie', 'South Africa', '61e8c02421e8e7628bb3419b695462ad4190ae0d78a5a43a4cfbaf76559a336f'),
    ('al-qudra', 'Al Qudra Cycle Track (Dubai)', 'United Arab Emirates', '113f0cedd738741d48a1d6a26072e2151d09ed34dc6c4902875bfbad4631bdb6'),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rides", type=Path, help="Atlas public Rides directory")
    parser.add_argument("stage", type=Path, help="New staging directory")
    args = parser.parse_args()
    catalog = []
    for slug, name, country, digest in COURSES:
        path = args.rides / (name + ".gpx")
        source = "osrm"
        if slug == "deichrundfahrt":
            # The export rounded heights to centimetres. Use the original
            # millimetres so the download joins the bundled RSVE ride.
            path = Path(__file__).resolve().parents[1] / "Resources/RSVE/Tracks/Deichrundfahrt.gpx"
            source = "rsve"
        elif slug == "al-qudra":
            source = "osm"
        data = path.read_bytes()
        if hashlib.sha256(data).hexdigest() != digest:
            parser.error(f"Unreviewed GPX for {slug}. Check geometry, privacy and credits before updating.")
        catalog.append(dict(id=slug, name=name, country=country, source=source, gpx=data.decode("utf-8")))

    args.stage.mkdir(mode=0o700)
    target = args.stage / "classics.json"
    target.write_text(json.dumps(catalog, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Staged {len(catalog)} classics in {target}")


if __name__ == "__main__":
    main()
