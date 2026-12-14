using UnrealBuildTool;

public class BallernUltraTarget : TargetRules
{
    public BallernUltraTarget(TargetInfo target) : base(target)
    {
        Type = TargetType.Game;
        DefaultBuildSettings = BuildSettingsVersion.V8;
        IncludeOrderVersion = EngineIncludeOrderVersion.Unreal5_9;
        ExtraModuleNames.Add("BallernUltra");
    }
}
