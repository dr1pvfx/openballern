"""Populate a local source cache with a small, pinned Poly Haven CC0 kit."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


# Original files from https://polyhaven.com/license. No API key or user account.
FILES = {
    "coastal_cliff_02/coastal_cliff_02.bin": "6717f1e620f71d2085a06be3ecc46c457d99780e4e3c9518f7d4ce55982b8fa7",
    "coastal_cliff_02/coastal_cliff_02_2k.gltf": "6a2a3e01af4479a298f82cefe9af4fe44a44c2300b2fb1b3ada1053a28c35fcc",
    "coastal_cliff_02/textures/coastal_cliff_02_arm_2k.jpg": "0aa3a5dc63df835a60cda51839d89fb83a7f5fbe6588d32569407c43f7c25c62",
    "coastal_cliff_02/textures/coastal_cliff_02_diff_2k.jpg": "f2d65dfc3480ee2df23f47d768aa2a285cf1cd1a1b8be5173aa333f8ece854b8",
    "coastal_cliff_02/textures/coastal_cliff_02_nor_gl_2k.jpg": "98f4d74f4f073c2a3b57b736fd30638381cc354a3955284ba4aa094d381086d1",
    "fir_tree_01/fir_tree_01.bin": "ba2ef15a1061a84c73b0a74643e88c118f801ce1664ca7a25a6a79bcc2c63790",
    "fir_tree_01/fir_tree_01_2k.gltf": "f9a463483151e7e699a7ff0f8e59dbba4a1a26965c5318e5d4c14fc87b82bf6f",
    "fir_tree_01/textures/fir_tree_01_bark_arm_2k.jpg": "774c585e2f92082de4bf2955ade4f405dc73bf62899a71b1876788ce21d54784",
    "fir_tree_01/textures/fir_tree_01_bark_diff_2k.jpg": "c3dbce0207d9b0e6d1ef3d2e3c3ba394722464c898e6d4eb6b76439ada76e0b3",
    "fir_tree_01/textures/fir_tree_01_bark_nor_gl_2k.jpg": "fc12db22e058f81340a4d4d08c0f2a50bb0a8960c9fc23a760e625bf2d9d1970",
    "fir_tree_01/textures/fir_tree_01_trunk_a_arm_2k.jpg": "16af3415ff42805b26443da5063d0dae3ea37475a1b65eced181c50ff785cb43",
    "fir_tree_01/textures/fir_tree_01_trunk_a_diff_2k.jpg": "34dc75688c783a9ecbbd79f072449f270baededb5787f556846c03759fa2f818",
    "fir_tree_01/textures/fir_tree_01_trunk_a_nor_gl_2k.jpg": "783e714a9916f411ed6686e2558f469e4b3e0de407c9e2ed797f97020b7bf6e9",
    "fir_tree_01/textures/fir_tree_01_trunk_b_arm_2k.jpg": "d865a74f5fcd3871e99898612fa93ce7bd9ab396cd9208794ca349d30aef8c8e",
    "fir_tree_01/textures/fir_tree_01_trunk_b_diff_2k.jpg": "ce30477f492b6aeee5c467350024fa375eb5f95e19f4ab60a2dc778c1559b696",
    "fir_tree_01/textures/fir_tree_01_trunk_b_nor_gl_2k.jpg": "e8c30af34534ae51f24f445b4a77f650f52f3e0771ef92ce834bbc148b2ad979",
    "fir_tree_01/textures/fir_tree_01_twig_arm_2k.jpg": "16f785953e0c72931c478801064b8e552675e76c62a2880bedc7e8e90593ca14",
    "fir_tree_01/textures/fir_tree_01_twig_diff_2k.jpg": "5504646d484a08649a9cd14402860063e69fd10072238f5afe72214e6bf478be",
    "fir_tree_01/textures/fir_tree_01_twig_nor_gl_2k.jpg": "874596561e6fa69ae6fc381e77180298441bd469b3918bb493436ea829ccd815",
    "namaqualand_cliff_01/namaqualand_cliff_01.bin": "401ecb3bcd3cdb655fa971a3db3a460055911fb35a3b18eaaeae0d860358ddda",
    "namaqualand_cliff_01/namaqualand_cliff_01_2k.gltf": "4bc082e507e04eda04fbf1bb54a6af6c59896f44d8d4194db164e6ab619e8833",
    "namaqualand_cliff_01/textures/namaqualand_cliff_01_arm_2k.jpg": "0269b15353fefca82f19e642618b91d9943f371373c5ccc9ddaf219a96a64a31",
    "namaqualand_cliff_01/textures/namaqualand_cliff_01_diff_2k.jpg": "72501708e40c12e315b24e606555193af0f89bc189d26072bc0021a1ca362ed0",
    "namaqualand_cliff_01/textures/namaqualand_cliff_01_nor_gl_2k.jpg": "d5d98996e8a1e7e901ccafc98c3c773b3cf628a8686b1bafc13e2b64de5f36c6",
    "rock_face_03/rock_face_03_arm_2k.jpg": "1921303981d12bccf72dd29d8a8daf823f1d9bb60400b447c64757203c1e2dad",
    "rock_face_03/rock_face_03_diff_2k.jpg": "644ee79df7ffbf5f6afc330b64dd3f33794bab8820915fe61ffe0c88ecfd7ece",
    "rock_face_03/rock_face_03_nor_dx_2k.png": "5015a7a17d037d54d97b043a864b58f2df3bb6cd7a4d92b04a72063c56aac0d7",
    "sand_02/sand_02_arm_2k.jpg": "f964c01e90381210f7f1a0e48a8a63368607c28efe733e161f09ba6e53077052",
    "sand_02/sand_02_diff_2k.jpg": "8d19fa2a0bdec258e9d6a84afcb7ea866506e6b461d75e65792d0865c0043b88",
    "sand_02/sand_02_nor_dx_2k.png": "ad6b69f441cf1bf1f1ab5ab0fdc0b4a8870b792ca1060d31a2348123521acdcb",
    "snow_02/snow_02_arm_2k.jpg": "b17b8e2f1be87aa72e024993b4353a897af041fb76e6a9b31887fb0c09eac2d2",
    "snow_02/snow_02_diff_2k.jpg": "d185c2853c7e674161789db4eed1c5708d85e4f6e3dcb5698209568adf02aa98",
    "snow_02/snow_02_nor_dx_2k.png": "a9b0ec89592a3ff112e57c7a9d5c4c3c562d6b7ddb3f85567432add9eca793ce",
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
    if path.parts[0] in ("boulder_01", "tree_small_02", "fir_tree_01", "coastal_cliff_02", "namaqualand_cliff_01"):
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
                            "--max-time", "300", "--max-filesize", "500000000",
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
    descriptor(tree.with_name("RoadTree.gltf"), scene)
    # One complete fir, with geometric needles. Leave the other two
    # variations and their source buffer on disk for future authoring.
    fir = root / "fir_tree_01/fir_tree_01_2k.gltf"
    scene = json.loads(fir.read_text())
    scene["scenes"] = [{"nodes": [0]}]
    scene["scene"] = 0
    scene["nodes"] = [{"mesh": 0, "name": "MountainFir"}]
    scene["meshes"] = scene["meshes"][:1]
    for material in scene["materials"]:
        material["alphaMode"] = "OPAQUE"
    descriptor(fir.with_name("MountainFir.gltf"), scene)


def descriptor(opaque, scene):
    contents = json.dumps(scene, sort_keys=True)
    if opaque.exists():
        if opaque.read_text() != contents:
            raise SystemExit(f"Unexpected generated descriptor at {opaque}")
    else:
        with opaque.open("x") as stream:
            stream.write(contents)


if __name__ == "__main__":
    fetch(Path(os.environ["OPENBALLERN_ULTRA_ASSETS"]))
