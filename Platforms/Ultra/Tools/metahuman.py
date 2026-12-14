"""Prepare a helmeted rider head locally. No auto-rig or cloud texture requests."""
import math
import unreal as ue

dest = "/Game/Ride"
tools = ue.AssetToolsHelpers.get_asset_tools()
assets = ue.get_editor_subsystem(ue.EditorAssetSubsystem)
creator = ue.get_editor_subsystem(ue.MetaHumanCharacterEditorSubsystem)


def save(asset):
    if not asset or not assets.save_loaded_asset(asset, False):
        raise RuntimeError(f"Unable to save {asset}")
    return asset


def texture(name, preview):
    path = f"{dest}/{name}"
    if assets.does_asset_exist(path):
        return ue.load_asset(path)
    result = ue.RideStage.prepare_portrait_texture(preview, name == "SprinterNormal")
    if not result:
        raise RuntimeError(f"Unable to store {name}")
    return save(result)


def skin(character):
    if assets.does_asset_exist(f"{dest}/Complexion"):
        return ue.load_asset(f"{dest}/Complexion")
    channels = {key.name.upper(): value for key, value in character.synthesized_face_textures.items()}
    albedo = texture("SprinterColor", channels["BASECOLOR"])
    normal = texture("SprinterNormal", channels["NORMAL"])
    mat = tools.create_asset("Complexion", dest, ue.Material, ue.MaterialFactoryNew())
    graph = ue.MaterialEditingLibrary
    for i, (image, slot, sampler) in enumerate((
        (albedo, ue.MaterialProperty.MP_BASE_COLOR, ue.MaterialSamplerType.SAMPLERTYPE_COLOR),
        (normal, ue.MaterialProperty.MP_NORMAL, ue.MaterialSamplerType.SAMPLERTYPE_NORMAL),
    )):
        node = graph.create_material_expression(mat, ue.MaterialExpressionTextureSample, -480, i * 360)
        node.set_editor_property("texture", image)
        node.set_editor_property("sampler_type", sampler)
        if image == albedo:
            tint = graph.create_material_expression(mat, ue.MaterialExpressionVectorParameter, -530, -270)
            tint.set_editor_property("parameter_name", "SkinTint")
            tint.set_editor_property("default_value", ue.LinearColor(1, 1, 1, 1))
            blend = graph.create_material_expression(mat, ue.MaterialExpressionMultiply, -210, -30)
            if not (graph.connect_material_expressions(node, "", blend, "A") and
                    graph.connect_material_expressions(tint, "", blend, "B")):
                raise RuntimeError("Unable to apply the Garage complexion")
            node = blend
        if not graph.connect_material_property(node, "", slot):
            raise RuntimeError(f"Unable to connect {slot}")
    return save(mat)


def head_mesh(source):
    mesh = ue.DynamicMesh()
    ue.GeometryScript_AssetUtils.copy_mesh_from_skeletal_mesh(
        source, mesh, ue.GeometryScriptCopyMeshFromAssetOptions(), ue.GeometryScriptMeshReadLOD())
    bones = ue.GeometryScript_BoneWeights

    def anchor(name):
        _, valid, bone = bones.get_bone_info(mesh, name)
        if not valid:
            raise RuntimeError(f"Cannot fit head without {name}")
        return bone.world_transform.translation

    # The visor obscures the eyes. Retain the detailed outer skin and crop the
    # shoulder section at the rider's neck. The host supplies the animated neck.
    materials = ue.GeometryScript_Materials
    for index in range(1, len(source.materials)):
        materials.delete_triangles_by_material_id(mesh, index)
    eye = (anchor("FACIAL_L_Eye") + anchor("FACIAL_R_Eye")) * 0.5
    direction = eye - anchor("head")
    yaw = -math.degrees(math.atan2(direction.y, direction.x))
    rotate = ue.Rotator(yaw=yaw)
    transforms = ue.GeometryScript_MeshTransforms
    transforms.transform_mesh(mesh, ue.Transform(location=eye * -1.0))
    transforms.transform_mesh(mesh, ue.Transform(location=[7.3, 0, -0.5], rotation=rotate))
    options = ue.GeometryScriptMeshPlaneCutOptions()
    options.flip_cut_side = True
    options.fill_holes = False
    ue.GeometryScript_MeshBooleans.apply_mesh_plane_cut(mesh, ue.Transform(location=[0, 0, -11.2]), options)
    box = ue.GeometryScript_MeshQueries.get_mesh_bounding_box(mesh)
    ue.log(f"ULTRA head bounds {box}")
    if not (-13 < box.min.z < -8 and 6 < box.max.z < 17 and 7 < box.max.x < 16):
        raise RuntimeError("Unexpected facial landmarks or head bounds")
    return mesh


def build():
    if assets.does_asset_exist(f"{dest}/Sprinter"):
        return
    character = tools.create_asset("SprinterSource", "/Game/RideLab", ue.MetaHumanCharacter,
                                   ue.new_object(type=ue.MetaHumanCharacterFactoryNew))
    if not character or not creator.try_add_object_to_edit(character):
        raise RuntimeError("Unable to create the local MetaHuman")
    try:
        # Keep the new character in memory. Only the small derived assets are
        # saved, so the ride has no dependency on the editor's Creator plugin.
        editable = [m for m in ue.ObjectIterator(ue.SkeletalMesh)
                    if "Face" in m.get_name() and m.get_path_name().startswith("/Engine/Transient.")]
        if not editable:
            raise RuntimeError("No editing mesh for the new character")
        mesh = head_mesh(editable[0])
        material = skin(character)
        options = ue.GeometryScriptCreateNewStaticMeshAssetOptions()
        options.enable_collision = False
        options.enable_recompute_tangents = True
        result, _ = ue.GeometryScript_NewAssetUtils.create_new_static_mesh_asset_from_mesh(
            mesh, f"{dest}/Sprinter", options)
        result.set_material(0, material)
        save(result)
    finally:
        creator.remove_object_to_edit(character)


build()
