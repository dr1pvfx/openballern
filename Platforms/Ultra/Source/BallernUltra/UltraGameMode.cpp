#include "UltraGameMode.h"
#include "RideStage.h"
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
#include "Engine/Engine.h"
#include "GameFramework/PlayerController.h"
#include "InputCoreTypes.h"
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

// OBU2 is intentionally smaller than a 2 KiB local datagram. The route
// origin, coordinates and speed are in metres, not Unreal centimetres.
struct FRoadFrame
{
    uint8 Tag[4];
    float Start, Distance, Speed, Grade, Watts, Cadence;
    float Samples[SampleCount][3];
    uint32 Rig, Page, View;
    FRideJoint Joints[32];

    bool IsValid() const
    {
        if (FMemory::Memcmp(Tag, "OBU2", 4) != 0 ||
            !FMath::IsFinite(Start) || !FMath::IsFinite(Distance) ||
            !FMath::IsFinite(Speed) || Speed < 0 || Speed > 200 ||
            !FMath::IsFinite(Grade) || !FMath::IsFinite(Watts) || !FMath::IsFinite(Cadence) ||
            ((View >> 4) & 15) > uint32(ERideWorld::Roam) ||
            Distance < 0 || Distance - Start < 15 || Distance - Start > 49)
        {
            return false;
        }
        for (const auto& Joint : Joints)
        {
            if (!FMath::IsNearlyEqual(Joint.Rotation().SizeSquared(), 1., .001)) return false;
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
static_assert(sizeof(FRoadFrame) == 2036 && PLATFORM_LITTLE_ENDIAN);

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
    const float Scale = FMath::Clamp(Canvas->SizeX / 1280.f, .75f, 3.f);
    UFont* Font = GEngine->GetLargeFont();
    const FString Text = FString::Printf(TEXT("%.1f km/h     %.0f W     %.0f rpm     %+.1f%%"),
                                         Kph, Watts, Cadence, Grade);
    float Width = 0, Height = 0;
    GetTextSize(Text, Width, Height, Font, Scale);
    const float X = (Canvas->SizeX - Width) * .5f;
    DrawRect(FLinearColor(.008f,.016f,.022f,.8f), X-14*Scale, 14*Scale, Width+28*Scale, Height+16*Scale);
    DrawRect(FLinearColor(1.f,.24f,.025f), X-14*Scale, 14*Scale, 3*Scale, Height+16*Scale);
    DrawText(Text, FLinearColor::White, X, 22*Scale, Font, Scale);
    if (!Credit.IsEmpty())
    {
        const float LabelScale = FMath::Max(.85f, Scale);
        TArray<FString> Words, Lines;
        Credit.ParseIntoArrayWS(Words);
        float W = 0, H = 0;
        FString Line;
        for (const FString& Word : Words)
        {
            const FString Next = Line.IsEmpty() ? Word : Line + TEXT(" ") + Word;
            GetTextSize(Next, W, H, nullptr, LabelScale);
            if (W > Canvas->SizeX - 24 && !Line.IsEmpty())
            {
                Lines.Add(Line);
                Line = Word;
                if (Lines.Num() == 5) break;
            }
            else Line = Next;
        }
        Lines.Add(Line);
        const float Top = Canvas->SizeY - (H+2)*Lines.Num() - 12;
        DrawRect(FLinearColor(0,0,0,.62), 0, Top, Canvas->SizeX, Canvas->SizeY - Top);
        for (int32 I=0; I<Lines.Num(); ++I)
            DrawText(Lines[I], FLinearColor::White, 12,
                     Top+6+I*(H+2), nullptr, LabelScale);
    }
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
#if WITH_EDITOR
    bSmoke = FParse::Param(FCommandLine::Get(), TEXT("UltraSmoke"));
    if (bSmoke) FParse::Value(FCommandLine::Get(), TEXT("UltraSequence="), SequenceDirectory);
    if (bSmoke && FParse::Param(FCommandLine::Get(), TEXT("UltraCapture"))) CaptureFrames = 120;
#endif
    LastPacket = FPlatformTime::Seconds();
    UWorld* World = GetWorld();
    Stage = World->SpawnActor<ARideStage>();
    Camera = World->SpawnActor<ACameraActor>();
    Camera->GetCameraComponent()->SetFieldOfView(84.f);
    auto& Post = Camera->GetCameraComponent()->PostProcessSettings;
    Post.bOverride_AutoExposureBias = true;
    Post.AutoExposureBias = -.22f;
    if (APlayerController* PC = World->GetFirstPlayerController())
    {
        PC->bAutoManageActiveCameraTarget = false;
        PC->SetViewTarget(Camera);
    }

    Sun = World->SpawnActor<ADirectionalLight>();
    auto* Light = CastChecked<UDirectionalLightComponent>(Sun->GetLightComponent());
    Light->SetMobility(EComponentMobility::Movable);
    Light->SetAtmosphereSunLight(true);
    Light->SetIntensity(6.5f);
    Light->SetLightColor(FLinearColor(1.f, .93f, .83f));
    Light->SetDynamicShadowDistanceMovableLight(16000.f);
    Sun->SetActorRotation(FRotator(-27, 128, 0));
    World->SpawnActor<ASkyAtmosphere>();
    Fill = World->SpawnActor<ASkyLight>()->GetLightComponent();
    Fill->SetMobility(EComponentMobility::Movable);
    Fill->SetIntensity(2.2f);
    Fill->RecaptureSky();
    Fog = World->SpawnActor<AExponentialHeightFog>()->GetComponent();
    Fog->SetMobility(EComponentMobility::Movable);
    Fog->SetFogHeightFalloff(.001f);
    Fog->SetFogDensity(.085f);
    Fog->SetStartDistance(2200.f);

    // Play in Editor gets a stationary material inspection strip. Only the
    // Swift host can move a ride or decide that it is finished.
    if (!bStream)
    {
#if WITH_EDITOR
        for (int32 I = 0; I < SampleCount; ++I) Road.Emplace(I * Step * 100, 0., 0.);
        Rebuild();
        MoveCamera(20.);
#else
        FPlatformMisc::RequestExit(false);
#endif
    }
}

void AUltraGameMode::LightCourse()
{
    struct FLighting
    {
        float Height, Azimuth, Strength, Bounce, Mist, Bias;
        FLinearColor Light, Haze;
    };
    const FLighting Day{27,128,6.5f,2.2f,.085f,-.22f,{1,.93f,.83f},{.45f,.62f,.80f}};
    FLighting Style = Day;
    switch (Course)
    {
    case ERideWorld::Azure:
        Style = {34, 253, 8, 2.3f,.049f,-.12f, {1,.91f,.76f}, {.50f,.79f,1}}; break;
    case ERideWorld::Dunes:
        Style = {14, 213, 7, 1.7f,.042f,-.17f, {1,.72f,.41f}, {1,.62f,.34f}}; break;
    case ERideWorld::Fjord:
        Style = {21, 235, 6, 2.9f,.054f,-.13f, {.89f,.95f,1}, {.37f,.64f,.82f}}; break;
    case ERideWorld::Alpine:
        Style = {26, 232, 8, 2.6f,.043f,.26f, {1,.95f,.89f}, {.70f,.85f,1}}; break;
    case ERideWorld::Blossom:
        Style = {19, 232, 6, 2.8f,.046f,.05f, {1,.81f,.72f}, {1,.64f,.74f}}; break;
    case ERideWorld::Canyon:
        Style = {16, 237, 7, 1.8f,.043f,-.20f, {1,.68f,.43f}, {.97f,.49f,.31f}}; break;
    case ERideWorld::Ember:
        Style = {4, 192, 4, 1.25f,.055f,-.62f, {1,.41f,.23f}, {.61f,.13f,.24f}}; break;
    case ERideWorld::Midnight:
        Style = {-5, 192, 1.5f, 1,.052f,-1.05f, {.32f,.48f,1}, {.046f,.037f,.21f}}; break;
    default: break;
    }
    Sun->SetActorRotation(FRotator(-Style.Height, Style.Azimuth, 0));
    auto* Light = CastChecked<UDirectionalLightComponent>(Sun->GetLightComponent());
    Light->SetLightColor(Style.Light);
    Light->SetIntensity(Style.Strength);
    Fill->SetIntensity(Style.Bounce);
    Fill->RecaptureSky();
    Fog->SetFogDensity(Style.Mist);
    Fog->SetFogInscatteringColor(Style.Haze);
    auto& Post = Camera->GetCameraComponent()->PostProcessSettings;
    Post.AutoExposureBias = Style.Bias;
    Post.bOverride_BloomIntensity = true;
    Post.BloomIntensity = Course == ERideWorld::Midnight ? 1.1f : .45f;
}

void AUltraGameMode::Tick(float DeltaSeconds)
{
    Super::Tick(DeltaSeconds);
    if (!bStream || !Camera) return;
    if (auto* Player = GetWorld()->GetFirstPlayerController())
    {
        if (!bSmoke && Player->WasInputKeyJustPressed(EKeys::V)) bPortrait = !bPortrait;
    }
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
        const auto Next = ERideWorld((Frame.View >> 4) & 15);
        const bool bNewWorld = Course != Next;
        Course = Next;
        if (bNewWorld) LightCourse();
        Stage->Apply(Frame.Rig, Frame.Page, Frame.Joints, Now, Course);
        const uint32 Angle = Frame.View & 15;
        if (View != Angle) bPortrait = false;
        View = Angle;
        if (bSmoke) bPortrait = CaptureFrames > 94;
#if WITH_EDITOR
        if (!SequenceDirectory.IsEmpty())
        {
            if (bNewWorld || Road.IsEmpty() || FMath::Abs(Frame.Distance - Distance) > 5) Warmup = 20;
            bPortrait = View == 5;
        }
#endif
        const bool bRebuild = bNewWorld || Anchor != Frame.Start || Incoming != Road || bSurvey != Stage->Surveyed()
            || (Stage->PageReady() && !bSurveyReady);
        bSurveyReady = Stage->PageReady();
        bSurvey = Stage->Surveyed();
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
                HUD->Credit = Course == ERideWorld::Roam && !bSurvey ?
                    TEXT("Waiting for streets. Check map coverage in openballern.") : Stage->Credit();
            }
        }
        if (bRebuild)
        {
            Road = MoveTemp(Incoming);
            if (Course != ERideWorld::Roam) Rebuild();
            else if (LandscapeRoot)
            {
                LandscapeRoot->Destroy();
                LandscapeRoot = nullptr;
            }
        }
        MoveCamera(Distance - Anchor);
#if WITH_EDITOR
        // A slow GPU can receive several copies of a pose. Save it once and
        // only after all of the requested survey tiles have been assembled.
        if (!SequenceDirectory.IsEmpty())
        {
            const uint32 Shot = Frame.View >> 8;
            if (Warmup > 0 && Stage->Ready() && (!Frame.Page || Stage->PageReady()))
            {
                --Warmup;
                return;
            }
            if (Shot && Shot != LastShot && Stage->Ready() && (!Frame.Page || Stage->PageReady())
                && !FScreenshotRequest::IsScreenshotRequested())
            {
                LastShot = Shot;
                FScreenshotRequest::RequestScreenshot(
                    SequenceDirectory / FString::Printf(TEXT("ride-%05u.png"), Shot), false, false);
            }
            return;
        }
#endif
#if PLATFORM_MAC
        // Verification requests the full cooked scene before accepting a
        // frame. During a ride the rider can appear while tiles stream in.
        static const bool Verify = FParse::Param(FCommandLine::Get(), TEXT("UltraVerify"));
        const uint8 Ready = !Stage->Ready() ? 2 : Verify && !Stage->HasFace() ? 3 :
            ((Verify && Frame.Page) || Course == ERideWorld::Roam) && !Stage->PageReady() ? 4 : 1;
        // A packaged test can distinguish an old queued acknowledgement
        // from the first complete frame after a world switch.
        const uint8 Reply = Verify && Ready == 1 ? 1 + uint8(Course)*16 : Ready;
        if (Ready == 1 || Verify) send(STDIN_FILENO, &Reply, 1, MSG_DONTWAIT | MSG_NOSIGNAL);
#endif
        if (bSmoke)
        {
            if (!Stage->Ready() || (Frame.Page && !Stage->PageReady())) return;
            if (CaptureFrames > 0)
            {
                if (CaptureFrames == 100)
                {
                    FScreenshotRequest::RequestScreenshot(FPaths::ProjectSavedDir() / TEXT("UltraPortrait.png"), false, false);
                }
                if (CaptureFrames == 60)
                {
                    FScreenshotRequest::RequestScreenshot(FPaths::ProjectSavedDir() / TEXT("UltraMotion.png"), false, false);
                }
                if (--CaptureFrames == 0)
                {
                    const FString File = FPaths::ProjectSavedDir() / TEXT("UltraCheck.png");
                    FScreenshotRequest::RequestScreenshot(File, false, false);
                }
                return;
            }
            if (FScreenshotRequest::IsScreenshotRequested()) return;
            UE_LOG(LogTemp, Display, TEXT("OBU2 road ready: samples=%d distance=%.2f speed=%.2f"), Road.Num(), Distance, Speed);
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
    const FVector Forward = (Sample(Along+.55) - Sample(Along-.55)).GetSafeNormal();
    const FVector Right = FVector::CrossProduct(FVector::UpVector, Forward).GetSafeNormal();
    const FVector Up = FVector::CrossProduct(Forward, Right).GetSafeNormal();
    const FVector Rider = Course == ERideWorld::Roam ? P : P + 148. * Right;
    const FQuat Orientation = FRotationMatrix::MakeFromXY(Forward, Right).ToQuat();
    double PoseTime = FPlatformTime::Seconds();
#if WITH_EDITOR
    // Recorded poses are already sampled on the fixed timeline. Complete
    // the live stream's 50 ms interpolation before requesting the still.
    if (!SequenceDirectory.IsEmpty()) PoseTime += .05;
#endif
    Stage->Animate(FTransform(Orientation, Rider), PoseTime);
    // Keep a useful view of the road ahead while framing both contact patches.
    FVector Eye = Rider - 398.*Forward - 92.*Right + 165.*Up;
    FVector Look = Rider + 83.*Up + 100.*Forward;
    float Fov = 69;
    if (bPortrait)
    {
        Eye = Rider + 125.*Forward + 82.*Right + 160.*Up;
        Look = Rider + 39.*Forward + 149.*Up;
        Fov = 60;
    }
    else if (View == 1)
    {
        Eye = Rider - 665.*Forward - 202.*Right + 324.*Up;
        Look = Rider + 100.*Up + 330.*Forward;
        Fov = 76;
    }
    else if (View == 2)
    {
        Eye = Rider + 66.*Forward + 155.*Up;
        Look = Eye + 100.*Forward - 6.*Up;
        Fov = 85;
    }
    else if (View == 4)
    {
        Eye = Rider + 318.*Right - 43.*Forward + 96.*Up;
        Look = Rider + 85.*Up;
        Fov = 61;
    }
    Camera->GetCameraComponent()->SetFieldOfView(Fov);
    Camera->SetActorLocationAndRotation(Eye, (Look-Eye).Rotation());
}
