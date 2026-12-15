"""Generate a private offline work list from aggregate visit counts."""

import argparse
import json
import os
from pathlib import Path

from .queue import demand_list


def report(source, atlas, out):
    items = demand_list(source)
    for row in items:
        row["installed"] = (atlas / str(row["x"]) / f"{row['y']}.atlas").is_file()
    template = Path(__file__).with_name("demand.html").read_text(encoding="utf8")
    with out.open("x", encoding="utf8") as file:
        file.write(template.replace("__TILES__", json.dumps(items).replace("<", r"\u003c")))


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--atlas", type=Path, required=True, help="Local directory of installed Atlas tiles")
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    report(args.source, args.atlas, args.out)
