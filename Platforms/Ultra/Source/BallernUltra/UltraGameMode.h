#pragma once

#include "CoreMinimal.h"
#include "GameFramework/GameModeBase.h"
#include "GameFramework/HUD.h"
#include "UltraGameMode.generated.h"

class ACameraActor;

UCLASS()
class AUltraHUD : public AHUD
{
    GENERATED_BODY()

public:
    virtual void DrawHUD() override;
    float Kph = 0, Grade = 0, Watts = 0, Cadence = 0;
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
    TArray<FVector> Road;
    double Anchor = -1;
    double Distance = 0;
    double Speed = 0;
    double LastPacket = 0;
    bool bSmoke = false;
    bool bStream = false;
    int32 CaptureFrames = 0;

    void Rebuild();
    void MoveCamera(double Along);
};
