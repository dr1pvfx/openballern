"""Generate runtime materials locally. The optional RoadKit provides surface detail."""

import unreal

graph = unreal.MaterialEditingLibrary
assets = unreal.get_editor_subsystem(unreal.EditorAssetSubsystem)
tools = unreal.AssetToolsHelpers.get_asset_tools()
dest = "/Game/Ride"


def create(name):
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

    if name in ("Course", "Relief", "Tide"):
        color = node(unreal.MaterialExpressionVertexColor, -1200, -180)
        glow = node(unreal.MaterialExpressionMultiply, -700, 420)
        wire(color, "", glow, "A")
        wire(color, "A", glow, "B")
        gain = node(unreal.MaterialExpressionMultiply, -370, 420, const_b=4.0)
        wire(glow, "", gain, "A")
        connect(gain, unreal.MaterialProperty.MP_EMISSIVE_COLOR)
        base = color
        if name != "Course":
            def sample(suffix, normal=False):
                tex = unreal.load_asset("/Game/RoadKit/asphalt_04_" + suffix + "_2k")
                sampler = unreal.MaterialSamplerType
                return node(unreal.MaterialExpressionTextureSample, -1150, 130 if normal else -550,
                            texture=tex, sampler_type=sampler.SAMPLERTYPE_NORMAL if normal else sampler.SAMPLERTYPE_COLOR)
            normal = sample("nor_dx", True)
            connect(normal, unreal.MaterialProperty.MP_NORMAL)
            if name == "Relief":
                # Break up broad colour bands while retaining the course palette.
                grain = node(unreal.MaterialExpressionMultiply, -800, -500, const_b=4.2)
                wire(sample("diff"), "", grain, "A")
                lift = node(unreal.MaterialExpressionAdd, -600, -500, const_b=0.28)
                wire(grain, "", lift, "A")
                base = node(unreal.MaterialExpressionMultiply, -300, -230)
                wire(lift, "", base, "A")
                wire(color, "", base, "B")
        connect(base, unreal.MaterialProperty.MP_BASE_COLOR)
        roughness = 0.21 if name == "Tide" else 0.83 if name == "Relief" else 0.56
        connect(node(unreal.MaterialExpressionConstant, -280, 160, r=roughness), unreal.MaterialProperty.MP_ROUGHNESS)
    elif name == "Survey":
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


def canopy(name, texture, tint, light):
    root = "/Game/RoadKit"
    if assets.does_asset_exist(f"{root}/{name}") or not assets.does_asset_exist(f"{root}/{texture}"):
        return
    mat = tools.create_asset(name, root, unreal.Material, unreal.MaterialFactoryNew())
    mat.set_editor_property("two_sided", True)
    sample = graph.create_material_expression(mat, unreal.MaterialExpressionTextureSample, -950, 0)
    sample.set_editor_property("texture", unreal.load_asset(f"{root}/{texture}"))
    tone = graph.create_material_expression(mat, unreal.MaterialExpressionConstant3Vector, -690, 130)
    tone.set_editor_property("constant", unreal.LinearColor(*tint, 1))
    lift = graph.create_material_expression(mat, unreal.MaterialExpressionAdd, -680, -100)
    lift.set_editor_property("const_b", light)
    color = graph.create_material_expression(mat, unreal.MaterialExpressionMultiply, -330, 0)
    if not (graph.connect_material_expressions(sample, "G", lift, "A") and
            graph.connect_material_expressions(lift, "", color, "A") and
            graph.connect_material_expressions(tone, "", color, "B") and
            graph.connect_material_property(color, "", unreal.MaterialProperty.MP_BASE_COLOR)):
        raise RuntimeError(f"Could not connect {name}")
    for usage in (unreal.MaterialUsage.MATUSAGE_NANITE, unreal.MaterialUsage.MATUSAGE_INSTANCED_STATIC_MESHES):
        graph.set_material_usage(mat, usage)
    if not assets.save_loaded_asset(mat, False):
        raise RuntimeError(f"Could not save {name}")


for asset in ("Cyclist", "Survey", "Course"):
    create(asset)
if assets.does_asset_exist("/Game/RoadKit/Asphalt"):
    create("Relief")
    create("Tide")
    canopy("Petals", "RoadTree/Textures/tree_small_02_leaves_diff-tree_small_02_leaves_alpha",
           (3.4, 1.1, 1.85), 0.11)
    canopy("Frost", "MountainFir/Textures/fir_tree_01_twig_diff-fir_tree_01_twig_alpha",
           (1.85, 2.45, 2.75), 0.065)
