"""Run inside the Unreal editor commandlet after fetch_art.py has verified all files."""

import os
from pathlib import Path
import unreal


ROOT = Path(os.environ["OPENBALLERN_ULTRA_ASSETS"])
DEST = "/Game/RoadKit"
ASSETS = unreal.get_editor_subsystem(unreal.EditorAssetSubsystem)
TOOLS = unreal.AssetToolsHelpers.get_asset_tools()
GRAPH = unreal.MaterialEditingLibrary


def import_file(relative, kind):
    task = unreal.AssetImportTask()
    task.set_editor_property("filename", str(ROOT / relative))
    task.set_editor_property("destination_path", DEST)
    task.set_editor_property("automated", True)
    task.set_editor_property("replace_existing", True)
    task.set_editor_property("save", True)
    TOOLS.import_asset_tasks([task])
    matches = [obj for obj in task.get_objects() if isinstance(obj, kind)]
    if len(matches) != 1:
        raise RuntimeError(f"Expected one {kind.__name__} from {relative}")
    return matches[0]


def surface(name, asset):
    if ASSETS.does_asset_exist(f"{DEST}/{name}"):
        return
    textures = []
    for channel, compression, sampler in [
        ("diff_2k.jpg", unreal.TextureCompressionSettings.TC_DEFAULT,
         unreal.MaterialSamplerType.SAMPLERTYPE_COLOR),
        ("nor_dx_2k.png", unreal.TextureCompressionSettings.TC_NORMALMAP,
         unreal.MaterialSamplerType.SAMPLERTYPE_NORMAL),
        ("arm_2k.jpg", unreal.TextureCompressionSettings.TC_MASKS,
         unreal.MaterialSamplerType.SAMPLERTYPE_MASKS),
    ]:
        texture = import_file(f"{asset}/{asset}_{channel}", unreal.Texture2D)
        texture.set_editor_property("compression_settings", compression)
        texture.set_editor_property("srgb", channel.startswith("diff"))
        if not ASSETS.save_loaded_asset(texture, False):
            raise RuntimeError(f"Could not save {texture.get_name()}")
        textures.append((texture, sampler))

    material = TOOLS.create_asset(name, DEST, unreal.Material, unreal.MaterialFactoryNew())
    nodes = []
    for index, (texture, sampler) in enumerate(textures):
        node = GRAPH.create_material_expression(
            material, unreal.MaterialExpressionTextureSample, -480, index * 340)
        node.set_editor_property("texture", texture)
        node.set_editor_property("sampler_type", sampler)
        nodes.append(node)
    for index, output, prop in [
        (0, "", unreal.MaterialProperty.MP_BASE_COLOR),
        (1, "", unreal.MaterialProperty.MP_NORMAL),
        (2, "R", unreal.MaterialProperty.MP_AMBIENT_OCCLUSION),
        (2, "G", unreal.MaterialProperty.MP_ROUGHNESS),
    ]:
        if not GRAPH.connect_material_property(nodes[index], output, prop):
            raise RuntimeError(f"Could not connect {prop}")
    # The headless importer saves the graph. The game compiles it on first use.
    if not ASSETS.save_loaded_asset(material, False):
        raise RuntimeError(f"Could not save {name}")


def prop(name, relative, foliage=False):
    path = f"{DEST}/{name}"
    if ASSETS.does_asset_exist(path):
        mesh = ASSETS.load_asset(path)
    else:
        mesh = import_file(relative, unreal.StaticMesh)
        if foliage:
            # The static mesh editor subsystem isn't running in a commandlet.
            settings = mesh.get_editor_property("nanite_settings")
            settings.set_editor_property("enabled", True)
            settings.set_editor_property("shape_preservation", unreal.NaniteShapePreservation.PRESERVE_AREA)
            settings.set_editor_property("fallback_target", unreal.NaniteFallbackTarget.PERCENT_TRIANGLES)
            settings.set_editor_property("fallback_percent_triangles", 0.02)
            mesh.set_editor_property("nanite_settings", settings)
        mesh = ASSETS.duplicate_loaded_asset(mesh, path)
        if not mesh:
            raise RuntimeError(f"Could not register {name}")

    # Interchange shares an engine parent. Set flags only on our local instances.
    for slot in mesh.get_editor_property("static_materials"):
        material = slot.get_editor_property("material_interface")
        if not isinstance(material, unreal.MaterialInstanceConstant) or not material.get_path_name().startswith(DEST + "/"):
            raise RuntimeError(f"Unexpected material on {name}")
        for usage in (unreal.MaterialUsage.MATUSAGE_NANITE, unreal.MaterialUsage.MATUSAGE_INSTANCED_STATIC_MESHES):
            if not GRAPH.has_material_usage(material, usage):
                GRAPH.set_material_usage_override(material, usage, True, True)
    if not ASSETS.save_directory(DEST):
        raise RuntimeError("Could not save the road kit")


surface("Asphalt", "asphalt_04")
surface("Grass", "grass_ground")
prop("Boulder", "boulder_01/boulder_01_2k.gltf")
prop("Tree", "tree_small_02/RoadTree.gltf", foliage=True)
surface("Sand", "sand_02")
surface("Snow", "snow_02")
surface("Stone", "rock_face_03")
prop("Crag", "namaqualand_cliff_01/namaqualand_cliff_01_2k.gltf")
prop("Cliff", "coastal_cliff_02/coastal_cliff_02_2k.gltf")
prop("Fir", "fir_tree_01/MountainFir.gltf", foliage=True)
unreal.log("Road kit imported")
