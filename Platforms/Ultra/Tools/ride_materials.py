"""Generate the two runtime materials locally, without importing external art."""

import unreal

graph = unreal.MaterialEditingLibrary
assets = unreal.get_editor_subsystem(unreal.EditorAssetSubsystem)
tools = unreal.AssetToolsHelpers.get_asset_tools()
dest = "/Game/Ride"


def create(name, survey):
    if assets.does_asset_exist(f"{dest}/{name}"):
        return
    mat = tools.create_asset(name, dest, unreal.Material, unreal.MaterialFactoryNew())
    mat.set_editor_property("two_sided", True)

    def node(kind, x, y, **settings):
        expr = graph.create_material_expression(mat, kind, x, y)
        for key, value in settings.items():
            expr.set_editor_property(key, value)
        return expr

    def wire(src, output, target, port):
        if not graph.connect_material_expressions(src, output, target, port):
            raise RuntimeError(f"Unable to wire {port}")

    def connect(expr, prop):
        if not graph.connect_material_property(expr, "", prop):
            raise RuntimeError(f"Unable to connect {prop}")

    if survey:
        texture = node(unreal.MaterialExpressionTextureSampleParameter2D, -780, 0,
                       parameter_name="Atlas", texture=unreal.load_asset("/Engine/EngineResources/DefaultTexture"))
        connect(texture, unreal.MaterialProperty.MP_BASE_COLOR)
        # Keep the photographic detail in shadow. Geometry still receives rider shadows.
        fill = node(unreal.MaterialExpressionMultiply, -360, 250, const_b=0.16)
        wire(texture, "", fill, "A")
        connect(fill, unreal.MaterialProperty.MP_EMISSIVE_COLOR)
        connect(node(unreal.MaterialExpressionConstant, -260, 100, r=0.94), unreal.MaterialProperty.MP_ROUGHNESS)
    else:
        connect(node(unreal.MaterialExpressionVertexColor, -400, -160), unreal.MaterialProperty.MP_BASE_COLOR)
        uv = node(unreal.MaterialExpressionTextureCoordinate, -700, 160)
        for i, prop in enumerate((unreal.MaterialProperty.MP_METALLIC, unreal.MaterialProperty.MP_ROUGHNESS)):
            mask = node(unreal.MaterialExpressionComponentMask, -350, 50+i*160, r=i == 0, g=i == 1, b=False, a=False)
            wire(uv, "", mask, "")
            connect(mask, prop)
    if not assets.save_loaded_asset(mat, False):
        raise RuntimeError(f"Could not save {name}")


create("Cyclist", False)
create("Survey", True)
