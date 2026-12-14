#pragma once

#include "CoreMinimal.h"
#include "GameFramework/GameModeBase.h"
#include "GameFramework/HUD.h"
#include "RideWorld.h"
#include "UltraGameMode.generated.h"

class ACameraActor;
class ARideStage;

UCLASS()
class AUltraHUD : public AHUD
{
    GENERATED_BODY()

public:
    virtual void DrawHUD() override;
    float Kph = 0, Grade = 0, Watts = 0, Cadence = 0;
    FString Credit;
};

UCLASS()
class AUltraGameMode : public AGameModeBase
{
    GENERATED_BODY()

public:
    AUltraGameMode();
    virtual void BeginPlay() override;
    virtual void Tick(float DeltaSeconds) override;

private:
    UPROPERTY()
    TObjectPtr<ACameraActor> Camera;
    UPROPERTY()
    TObjectPtr<AActor> LandscapeRoot;
    UPROPERTY()
    TObjectPtr<ARideStage> Stage;
    UPROPERTY()
    TObjectPtr<class ADirectionalLight> Sun;
    UPROPERTY()
    TObjectPtr<class USkyLightComponent> Fill;
    UPROPERTY()
    TObjectPtr<class UExponentialHeightFogComponent> Fog;
    ERideWorld Course = ERideWorld::Route;
    TArray<FVector> Road;
    double Anchor = -1;
    double Distance = 0;
    double Speed = 0;
    double LastPacket = 0;
    bool bSmoke = false;
    bool bStream = false;
    int32 CaptureFrames = 0;
#if WITH_EDITOR
    FString SequenceDirectory;
    uint32 LastShot = 0;
    int32 Warmup = 0;
#endif
    uint32 View = 0;
    bool bPortrait = false;
    bool bSurvey = false;
    bool bSurveyReady = false;

    void Rebuild();
    void LightCourse();
    void MoveCamera(double Along);
};
