using UnrealBuildTool;

public class BallernUltraEditorTarget : TargetRules
{
    public BallernUltraEditorTarget(TargetInfo target) : base(target)
    {
        Type = TargetType.Editor;
        DefaultBuildSettings = BuildSettingsVersion.V8;
        IncludeOrderVersion = EngineIncludeOrderVersion.Unreal5_9;
        ExtraModuleNames.Add("BallernUltra");
    }
}
