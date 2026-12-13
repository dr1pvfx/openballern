#include "UltraGameMode.h"
#include "Camera/CameraActor.h"
#include "Camera/CameraComponent.h"
#include "Components/DirectionalLightComponent.h"
#include "Components/ExponentialHeightFogComponent.h"
#include "Components/SkyAtmosphereComponent.h"
#include "Components/SkyLightComponent.h"
#include "Engine/DirectionalLight.h"
#include "Engine/ExponentialHeightFog.h"
#include "Engine/SkyLight.h"
#include "Engine/World.h"
#include "Engine/Canvas.h"
#include "GameFramework/PlayerController.h"
#include "Modules/ModuleManager.h"
#include "UnrealClient.h"
#if PLATFORM_MAC
#include <sys/socket.h>
#include <unistd.h>
#endif

IMPLEMENT_PRIMARY_GAME_MODULE(FDefaultGameModuleImpl, BallernUltra, "BallernUltra");

namespace
{
constexpr int32 SampleCount = 129;
constexpr double Step = 2.0;

// OBU1 is intentionally smaller than a 2 KiB local datagram. The route
// origin, coordinates and speed are in metres, not Unreal centimetres.
struct FRoadFrame
{
    uint8 Tag[4];
    float Start, Distance, Speed, Grade, Watts, Cadence;
    float Samples[SampleCount][3];

    bool IsValid() const
    {
        if (FMemory::Memcmp(Tag, "OBU1", 4) != 0 ||
            !FMath::IsFinite(Start) || !FMath::IsFinite(Distance) ||
            !FMath::IsFinite(Speed) || Speed < 0 || Speed > 200 ||
            !FMath::IsFinite(Grade) || !FMath::IsFinite(Watts) || !FMath::IsFinite(Cadence) ||
            Distance < 0 || Distance - Start < 15 || Distance - Start > 49)
        {
            return false;
        }
        for (const auto& Point : Samples)
        {
            for (float V : Point)
            {
                if (!FMath::IsFinite(V) || FMath::Abs(V) > 1.e8f) return false;
            }
        }
        return true;
    }
};
static_assert(sizeof(FRoadFrame) == 1576 && PLATFORM_LITTLE_ENDIAN);

bool ReadLatest(FRoadFrame& Latest)
{
    bool bReceived = false;
#if PLATFORM_MAC
    // Bound the drain even when the host is faster than the renderer.
    for (int32 I = 0; I < 32; ++I)
    {
        uint8 Buffer[sizeof(FRoadFrame) + 1];
        const ssize_t Count = recv(STDIN_FILENO, Buffer, sizeof(Buffer), MSG_DONTWAIT);
        if (Count < 0) break;
        if (Count == 4 && FMemory::Memcmp(Buffer, "STOP", 4) == 0)
        {
            FPlatformMisc::RequestExit(false);
            break;
        }
        if (Count != sizeof(FRoadFrame)) continue;
        FRoadFrame Candidate;
        FMemory::Memcpy(&Candidate, Buffer, sizeof(Candidate));
        if (Candidate.IsValid())
        {
            Latest = Candidate;
            bReceived = true;
        }
    }
#endif
    return bReceived;
}
}

void AUltraHUD::DrawHUD()
{
    Super::DrawHUD();
    if (!Canvas) return;
    const float Scale = FMath::Clamp(Canvas->SizeX / 900.f, 1.f, 3.f);
    const FString Text = FString::Printf(TEXT("%.1f km/h     %.0f W     %.0f rpm     %+.1f%%"),
                                         Kph, Watts, Cadence, Grade);
    float Width = 0, Height = 0;
    GetTextSize(Text, Width, Height, nullptr, Scale);
    const float X = (Canvas->SizeX - Width) * .5f;
    DrawRect(FLinearColor(.008f,.016f,.022f,.8f), X-14*Scale, 14*Scale, Width+28*Scale, Height+16*Scale);
    DrawRect(FLinearColor(1.f,.24f,.025f), X-14*Scale, 14*Scale, 3*Scale, Height+16*Scale);
    DrawText(Text, FLinearColor::White, X, 22*Scale, nullptr, Scale);
}

AUltraGameMode::AUltraGameMode()
{
    PrimaryActorTick.bCanEverTick = true;
    DefaultPawnClass = nullptr;
    HUDClass = AUltraHUD::StaticClass();
}

void AUltraGameMode::BeginPlay()
{
    Super::BeginPlay();
    bStream = FParse::Param(FCommandLine::Get(), TEXT("UltraStream"));
    bSmoke = FParse::Param(FCommandLine::Get(), TEXT("UltraSmoke"));
    if (bSmoke && FParse::Param(FCommandLine::Get(), TEXT("UltraCapture"))) CaptureFrames = 120;
    LastPacket = FPlatformTime::Seconds();
    UWorld* World = GetWorld();
    Camera = World->SpawnActor<ACameraActor>();
    Camera->GetCameraComponent()->SetFieldOfView(84.f);
    if (APlayerController* PC = World->GetFirstPlayerController())
    {
        PC->bAutoManageActiveCameraTarget = false;
        PC->SetViewTarget(Camera);
    }

    auto* Sun = World->SpawnActor<ADirectionalLight>();
    auto* Light = CastChecked<UDirectionalLightComponent>(Sun->GetLightComponent());
    Light->SetMobility(EComponentMobility::Movable);
    Light->SetAtmosphereSunLight(true);
    Light->SetIntensity(6.5f);
    Light->SetLightColor(FLinearColor(1.f, .85f, .66f));
    Light->SetDynamicShadowDistanceMovableLight(16000.f);
    Sun->SetActorRotation(FRotator(-27, 128, 0));
    World->SpawnActor<ASkyAtmosphere>();
    auto* Fill = World->SpawnActor<ASkyLight>()->GetLightComponent();
    Fill->SetMobility(EComponentMobility::Movable);
    Fill->RecaptureSky();
    auto* Fog = World->SpawnActor<AExponentialHeightFog>()->GetComponent();
    Fog->SetMobility(EComponentMobility::Movable);
    Fog->SetFogHeightFalloff(.001f);
    Fog->SetFogDensity(.085f);
    Fog->SetStartDistance(2200.f);

    // Play in Editor gets a stationary material inspection strip. Only the
    // Swift host can move a ride or decide that it is finished.
    if (!bStream)
    {
        for (int32 I = 0; I < SampleCount; ++I) Road.Emplace(I * Step * 100, 0., 0.);
        Rebuild();
        MoveCamera(20.);
    }
}

void AUltraGameMode::Tick(float DeltaSeconds)
{
    Super::Tick(DeltaSeconds);
    if (!bStream || !Camera) return;
    const double Now = FPlatformTime::Seconds();
    FRoadFrame Frame;
    const bool bReceived = ReadLatest(Frame);
    if (bReceived)
    {
        TArray<FVector> Incoming;
        Incoming.Reserve(SampleCount);
        for (const auto& P : Frame.Samples)
        {
            Incoming.Emplace(double(P[0]) * 100, double(P[1]) * 100, double(P[2]) * 100);
        }
        const bool bRebuild = Anchor != Frame.Start || Incoming != Road;
        Anchor = Frame.Start;
        Distance = Frame.Distance;
        Speed = Frame.Speed;
        LastPacket = Now;
        if (auto* PC = GetWorld()->GetFirstPlayerController())
        {
            if (auto* HUD = Cast<AUltraHUD>(PC->GetHUD()))
            {
                HUD->Kph = Frame.Speed * 3.6f;
                HUD->Grade = Frame.Grade;
                HUD->Watts = Frame.Watts;
                HUD->Cadence = Frame.Cadence;
            }
        }
        if (bRebuild)
        {
            Road = MoveTemp(Incoming);
            Rebuild();
        }
        MoveCamera(Distance - Anchor);
#if PLATFORM_MAC
        const uint8 Ready = 1;
        send(STDIN_FILENO, &Ready, 1, MSG_DONTWAIT | MSG_NOSIGNAL);
#endif
        if (bSmoke)
        {
            if (CaptureFrames > 0)
            {
                if (--CaptureFrames == 0)
                {
                    const FString File = FPaths::ProjectSavedDir() / TEXT("UltraCheck.png");
                    FScreenshotRequest::RequestScreenshot(File, false, false);
                }
                return;
            }
            if (FScreenshotRequest::IsScreenshotRequested()) return;
            UE_LOG(LogTemp, Display, TEXT("OBU1 road ready: samples=%d distance=%.2f speed=%.2f"), Road.Num(), Distance, Speed);
            FPlatformMisc::RequestExit(false);
            return;
        }
    }
    const double Age = Now - LastPacket;
    if (Age > 10.)
    {
        FPlatformMisc::RequestExit(false);
        return;
    }
    // A missing frame can only move the camera a fraction of a second.
    if (!bReceived && Road.Num()) MoveCamera(Distance - Anchor + Speed * FMath::Clamp(Age, 0., .08));
}

void AUltraGameMode::MoveCamera(double Along)
{
    auto Sample = [this](double Metres)
    {
        const double T = FMath::Clamp(Metres / Step, 1., double(Road.Num() - 3));
        const int32 I = FMath::FloorToInt(T);
        return FMath::CubicInterp(Road[I], (Road[I+1] - Road[I-1]) * .5,
                                  Road[I+1], (Road[I+2] - Road[I]) * .5, T-I);
    };
    const FVector P = Sample(Along);
    const FVector Forward = (Sample(Along+4) - P).GetSafeNormal();
    const FVector Right = FVector::CrossProduct(FVector::UpVector, Forward).GetSafeNormal();
    const FVector Eye = P + 148. * Right + 154. * FVector::UpVector;
    Camera->SetActorLocationAndRotation(Eye, (Forward - .065 * FVector::UpVector).Rotation());
}
