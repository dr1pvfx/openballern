"""Populate a local source cache with a small, pinned Poly Haven CC0 kit."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


# Original files from https://polyhaven.com/license. No API key or user account.
FILES = {
    "asphalt_04/asphalt_04_diff_2k.jpg": "e02ac16d23ea97008c2507cf58bfad7c18a3b5933b5bdea14f7f90f33a784976",
    "asphalt_04/asphalt_04_nor_dx_2k.png": "8e168c7cee3243947b55a28c08032cadfaf9e86f6c7d36fb14a3251389f2372e",
    "asphalt_04/asphalt_04_arm_2k.jpg": "c302965bb3c3efc151215a797b9996e941d68f1f167c514f15fb008bdcac2479",
    "grass_ground/grass_ground_diff_2k.jpg": "4272bddc71a7fa659d1deeb13a9df8c42e68a5ac8cde7523187e4a081e028258",
    "grass_ground/grass_ground_nor_dx_2k.png": "e313fbb0c55ed5c8891ac94b3e3057b3a893626848fe93f07f86036d0d27a6e3",
    "grass_ground/grass_ground_arm_2k.jpg": "79554d3cb2c1cbf4351960e16bc6bba004fa3112d256ff1b500ac994694b5673",
    "boulder_01/boulder_01_2k.gltf": "52d118b56748a18509e4ec0075d07b254d72a0401793f22363c0bb3a682e7361",
    "boulder_01/boulder_01.bin": "7f5b06503d62bd95bfe9c6b8a354a5cc8ff04a4d271a8cf87a3e3125db4232d7",
    "boulder_01/textures/boulder_01_nor_gl_2k.jpg": "5174b318712ac7725cbcb55d422607f9c66d7f8d035c5412ab897b5939e2db6b",
    "boulder_01/textures/boulder_01_diff_2k.jpg": "90bbaa17c1fe0254d2b0b6e5148264fa834953a72724d566f14af029eebe3ca3",
    "boulder_01/textures/boulder_01_arm_2k.jpg": "ab52859dde519b4822111aa60916b6d21f8a6966c67b6cec44d1cd0775b8a86a",
    "tree_small_02/tree_small_02_2k.gltf": "a1a7c8a145c811392457c111bff8192146f655a75b5de163ec659cd32af17726",
    "tree_small_02/tree_small_02.bin": "8da6c3c389ad8748286d1b7488cd827f75ebdad9d8f59ef7dfb0916df5edc634",
    "tree_small_02/textures/tree_small_02_branch_nor_gl_2k.jpg": "368505992d867bb50eccc00d77940a7a3eaf32f42de9f536d105407b0d6df3fd",
    "tree_small_02/textures/tree_small_02_branch_diff_2k.jpg": "9032de9e063ee7e3763a6b10d19d89302f5776e85a966b6dd1c3a5634b2a80e1",
    "tree_small_02/textures/tree_small_02_branch_arm_2k.jpg": "82da928cc4e8a45c559f6abe8053227c7ae6cc14eb8d026a30c203aedd087042",
    "tree_small_02/textures/tree_small_02_leaves_nor_gl_2k.jpg": "40c956e345430562cdb4d0470c7d499aa160f1fa3dd7555d88be2dedf0d7ff2e",
    "tree_small_02/textures/tree_small_02_leaves_diff_2k.jpg": "6c984a46861562f2a20381c54106aa5e07ce0d3fce785907f8d263157e7561af",
    "tree_small_02/textures/tree_small_02_leaves_arm_2k.jpg": "a126c0d92b60c44c0664e4d3651831970e259b0d5a1fb39ebb67081cbecaca96",
    "tree_small_02/textures/tree_small_02_nor_gl_2k.jpg": "cb7897fc0aea602964836116ecf631614ece2970f579647fe1070bccb428fe89",
    "tree_small_02/textures/tree_small_02_diff_2k.jpg": "4ab3210b6ec6bb1181145500bca71d1c1f81ead6baaa8600f5979c2cec50c6a4",
    "tree_small_02/textures/tree_small_02_arm_2k.jpg": "e96b4e84e9786b982d01562e0d249f6e58db1b656dd511db7c034d6ed60b1c92",
}


def source(path):
    root = "https://dl.polyhaven.org/file/ph-assets"
    ext = path.suffix[1:]
    if path.parts[0] in ("boulder_01", "tree_small_02"):
        folder = {"jpg": "jpg/2k", "gltf": "gltf/2k", "bin": "gltf/8k"}[ext]
        return f"{root}/Models/{folder}/{path.parts[0]}/{path.name}"
    return f"{root}/Textures/{ext}/2k/{path}"


def digest(path):
    with path.open("rb") as stream:
        result = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
        return result.hexdigest()


def fetch(root):
    print("Checking the Poly Haven CC0 road kit")
    for relative, expected in FILES.items():
        dest = root / relative
        if dest.exists():
            if digest(dest) != expected:
                raise SystemExit(f"Unexpected contents at {dest}. Move the file aside to retry.")
            continue
        dest.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=dest.parent) as stage:
            download = Path(stage) / "download"
            subprocess.run(["curl", "--fail", "--silent", "--show-error", "--retry", "2",
                            "--max-time", "300", "--max-filesize", "134217728",
                            "--user-agent", "openballern/ULTRA", "--output", str(download),
                            source(Path(relative))], check=True)
            if digest(download) != expected:
                raise SystemExit(f"Unexpected Poly Haven checksum for {relative}")
            download.replace(dest)
    print(f"Verified {len(FILES)} source files")
    # This model uses geometry for each leaf. Its JPEG has no alpha channel.
    # Import an opaque version for Nanite without modifying the original glTF.
    tree = root / "tree_small_02/tree_small_02_2k.gltf"
    scene = json.loads(tree.read_text())
    scene["nodes"][0]["name"] = "RoadTree"
    for material in scene["materials"]:
        if material["name"] == "tree_small_02_leaves":
            material["alphaMode"] = "OPAQUE"
    opaque = tree.with_name("RoadTree.gltf")
    contents = json.dumps(scene, sort_keys=True)
    if opaque.exists():
        if opaque.read_text() != contents:
            raise SystemExit(f"Unexpected generated descriptor at {opaque}")
    else:
        with opaque.open("x") as stream:
            stream.write(contents)


if __name__ == "__main__":
    fetch(Path(os.environ["OPENBALLERN_ULTRA_ASSETS"]))
