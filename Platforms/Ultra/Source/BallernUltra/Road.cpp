#include "UltraGameMode.h"
#include "RideStage.h"
#include "Components/InstancedStaticMeshComponent.h"
#include "Engine/StaticMesh.h"
#include "Engine/World.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "Misc/PackageName.h"
#include "ProceduralMeshComponent.h"

namespace
{
// The optional kit is generated locally. A clean checkout still renders.
template<class T>
T* RoadAsset(const TCHAR* Package)
{
    if (!FPackageName::DoesPackageExist(Package)) return nullptr;
    const FString Object = FString(Package) + TEXT(".") + FPackageName::GetShortName(Package);
    return LoadObject<T>(nullptr, *Object);
}

UMaterialInstanceDynamic* Tint(UObject* Outer, const FColor& Color)
{
    auto* Parent = LoadObject<UMaterialInterface>(nullptr, TEXT("/Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial"));
    auto* Result = UMaterialInstanceDynamic::Create(Parent, Outer);
    Result->SetVectorParameterValue(TEXT("Color"), FLinearColor::FromSRGBColor(Color));
    return Result;
}

// Combine the full road ribbon into one section per surface. All winding,
// UVs and heights are shared across adjacent 2 m intervals.
struct FRibbon
{
    TArray<FVector> Vertices, Normals;
    TArray<FProcMeshTangent> Tangents;
    TArray<FVector2D> UV;
    TArray<int32> Indices;
    double Tile;

    explicit FRibbon(double TileMetres = 4.) : Tile(TileMetres) {}

    void Quad(const FVector& A, const FVector& B, const FVector& C, const FVector& D,
              double Metre, double Width)
    {
        const int32 At = Vertices.Num();
        Vertices.Append({A, B, C, D});
        const FVector Up = FVector::CrossProduct(C-A, B-A).GetSafeNormal();
        const FProcMeshTangent Across((B-A).GetSafeNormal(), true);
        for (int32 I=0; I<4; ++I)
        {
            Normals.Add(Up);
            Tangents.Add(Across);
        }
        const double U = Width / Tile, V = Metre / Tile, Next = (Metre+2.) / Tile;
        UV.Append({{0, V}, {U, V}, {U, Next}, {0, Next}});
        Indices.Append({At, At+1, At+2, At, At+2, At+3});
    }

    void Finish(UProceduralMeshComponent* Mesh, int32 Section, const FColor& Color, const TCHAR* Asset = nullptr)
    {
        Mesh->CreateMeshSection(Section, Vertices, Indices, Normals, UV, {}, Tangents, false);
        UMaterialInterface* Material = Asset ? RoadAsset<UMaterialInterface>(Asset) : nullptr;
        Mesh->SetMaterial(Section, Material ? Material : Tint(Mesh, Color));
    }
};

UInstancedStaticMeshComponent* Batch(AActor* Owner, UStaticMesh* Asset)
{
    auto* BatchMesh = NewObject<UInstancedStaticMeshComponent>(Owner);
    BatchMesh->SetupAttachment(Owner->GetRootComponent());
    BatchMesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    BatchMesh->SetCanEverAffectNavigation(false);
    BatchMesh->SetStaticMesh(Asset);
    BatchMesh->RegisterComponent();
    return BatchMesh;
}

UInstancedStaticMeshComponent* Batch(AActor* Owner, const TCHAR* Asset, const FColor& Color)
{
    auto* BatchMesh = Batch(Owner, LoadObject<UStaticMesh>(nullptr, Asset));
    BatchMesh->SetMaterial(0, Tint(BatchMesh, Color));
    return BatchMesh;
}

// Scanned cliffs have different pivots and long axes. Fit the short axis
// across the slope, then reject anything whose footprint reaches a bend.
void PlaceCliff(UInstancedStaticMeshComponent* Walls, const TArray<FVector>& Path,
                int32 At, const FVector& Across, bool bCoast, FRandomStream& Seed)
{
    const FBox Bounds = Walls->GetStaticMesh()->GetBoundingBox();
    const FVector Size = Bounds.GetSize();
    if (Size.GetMin() <= 0.) return;
    const bool bLongX = Size.X > Size.Y;
    const double Depth = bCoast ? 840. : 515.;
    const double Length = bCoast ? 2670. : 1080.;
    const double Rise = Seed.FRandRange(.76f, 1.65f) * (bCoast ? 1220. : 720.);
    const FVector Scale((bLongX ? Length : Depth) / Size.X,
                        (bLongX ? Depth : Length) / Size.Y, Rise / Size.Z);
    const FRotator Rotation(0., Across.Rotation().Yaw + (bLongX ? -90. : 0.), 0.);
    const FVector Center = Path[At] - Across * (Depth*.5 + 570.) + FVector(0,0,Rise*.5-195.);
    const FTransform Transform(Rotation, Center-Rotation.RotateVector(Bounds.GetCenter()*Scale), Scale);
    // Samples are 2 m apart. The extra metre protects the whole interval.
    for (const FVector& Sample : Path)
    {
        const auto Local = Rotation.UnrotateVector(Sample-Center);
        const double X = FMath::Max(0., FMath::Abs(Local.X) - Size.X*Scale.X*.5);
        const double Y = FMath::Max(0., FMath::Abs(Local.Y) - Size.Y*Scale.Y*.5);
        if (X*X + Y*Y < 540.*540.) return;
    }
    Walls->AddInstance(Transform);
}
}

void AUltraGameMode::Rebuild()
{
    if (LandscapeRoot) LandscapeRoot->Destroy();
    LandscapeRoot = GetWorld()->SpawnActor<AActor>();
    auto* Mesh = NewObject<UProceduralMeshComponent>(LandscapeRoot);
    LandscapeRoot->SetRootComponent(Mesh);
    Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    Mesh->SetCanEverAffectNavigation(false);
    Mesh->RegisterComponent();
    FRibbon Asphalt(4.04), Paint, Verge(2.51), Gravel, Kerb, Gutter;
    TArray<FVector> Right;
    for (int32 I = 0; I < Road.Num(); ++I)
    {
        const FVector Line = Road[FMath::Min(I+1, Road.Num()-1)] - Road[FMath::Max(I-1, 0)];
        Right.Add(FVector::CrossProduct(FVector::UpVector, Line).GetSafeNormal());
    }
    auto Point = [this, &Right](int32 I, double Offset, double Height)
    {
        return Road[I] + Right[I] * Offset + FVector::UpVector * Height;
    };

    const bool bCourse = bSurvey && Course != ERideWorld::Route;
    auto* Timber = bSurvey ? nullptr : Batch(LandscapeRoot, TEXT("/Engine/BasicShapes/Cube.Cube"), FColor(154, 126, 87));
    UStaticMesh* Tree = RoadAsset<UStaticMesh>(TEXT("/Game/RoadKit/Tree"));
    auto* Trees = Tree ? Batch(LandscapeRoot, Tree) : nullptr;
    UStaticMesh* Boulder = bSurvey && !bCourse ? nullptr : RoadAsset<UStaticMesh>(TEXT("/Game/RoadKit/Boulder"));
    auto* Rocks = Boulder ? Batch(LandscapeRoot, Boulder) : nullptr;
    const bool bCoast = bCourse && (Course == ERideWorld::Fjord || Course == ERideWorld::Azure);
    const bool bRidge = bCourse && (Course == ERideWorld::Ember || Course == ERideWorld::Canyon ||
                                   Course == ERideWorld::Alpine);
    UStaticMesh* Stone = bCoast ? RoadAsset<UStaticMesh>(TEXT("/Game/RoadKit/Cliff")) :
        bRidge ? RoadAsset<UStaticMesh>(TEXT("/Game/RoadKit/Crag")) : nullptr;
    auto* Walls = Stone ? Batch(LandscapeRoot, Stone) : nullptr;
    for (int32 I=0; I+1<Road.Num(); ++I)
    {
        const int32 Metre = FMath::RoundToInt(Anchor) + I * 2;
        if (bCourse)
        {
            // The authored section already owns its road, paint and verge.
            // Plant detailed foreground assets on the flat 4–5 m shoulder.
            if (Course == ERideWorld::Midnight) continue;
            FRandomStream Seed(Metre * 41);
            const FRotator Yaw(0, Seed.FRandRange(0, 360), 0);
            if (Rocks && Seed.FRand() < .38f)
            {
                const double Scale = Seed.FRandRange(.13f, .44f);
                Rocks->AddInstance(FTransform(Yaw, Point(I,-487,-7), FVector(Scale)));
            }
            if (Walls && Metre % (bCoast ? 24 : 8) == 0 && Seed.FRand() < .78f)
            {
                PlaceCliff(Walls, Road, I, Right[I], bCoast, Seed);
            }
            continue;
        }
        auto Strip = [&](FRibbon& S, double A, double B, double H1, double H2)
        {
            S.Quad(Point(I,A,H1), Point(I,B,H2), Point(I+1,B,H2), Point(I+1,A,H1),
                   Metre, (B-A)/100.);
        };
        Strip(Asphalt, -360, 360, 0, 0);
        if (Metre % 8 == 0) Strip(Paint, -5, 5, 1, 1);
        for (int32 Side : {-1, 1})
        {
            const double X = Side * 332;
            Strip(Paint, X-6, X+6, 1, 1);
            if (bSurvey)
            {
                // Fit a drain, bevelled stone kerb and narrow planted verge
                // inside the lane cleared by the host. Sink the outer edge
                // into the survey instead of stretching it across the road.
                auto Edge = [&](FRibbon& S, double A, double B, double H1, double H2)
                {
                    if (Side > 0) Strip(S, A, B, H1, H2);
                    else Strip(S, -B, -A, H2, H1);
                };
                Edge(Gutter, 360, 382, 0, -1.5);
                Edge(Kerb, 382, 383, -1.5, 9);
                Edge(Kerb, 383, 386, 9, 12);
                Edge(Kerb, 386, 401, 12, 12);
                Edge(Verge, 401, 496, 11, 6);
                Edge(Verge, 496, 575, 6, -45);
                if (Trees && Metre % 10 == 0 &&
                    (Stage->HasCover(Point(I, Side*914, 0)) || Stage->HasCover(Point(I, Side*1250, 0))))
                {
                    FRandomStream Seed(Metre * 41 + Side);
                    const double Scale = Seed.FRandRange(1.35f, 1.90f);
                    const FRotator Rotation(0., Seed.FRandRange(0.f, 360.f), 0.);
                    Trees->AddInstance(FTransform(Rotation, Point(I, Side*467, -5), FVector(Scale)));
                }
                continue;
            }
            if (Side > 0)
            {
                Strip(Gravel, 360, 475, 0, -8);
                Strip(Verge, 475, 6500, -8, 460);
            }
            else
            {
                Strip(Gravel, -475, -360, -8, 0);
                Strip(Verge, -6500, -475, 280, -8);
            }
            // Seed by absolute route distance so a new window keeps existing foliage.
            FRandomStream Random(Metre * 41 + Side);
            if (Rocks && Side > 0 && Metre % 12 == 0 && Random.FRand() < .75f)
            {
                const double Scale = Random.FRandRange(.45f, 1.4f);
                const FRotator Rotation(0., Random.FRandRange(0.f, 360.f), 0.);
                Rocks->AddInstance(FTransform(Rotation, Point(I, Random.FRandRange(550.f, 760.f), -8),
                                              FVector(Scale)));
            }
            if (Trees && Metre % 6 == 0)
            {
                // Match both rows of roots to the slope of the verge above.
                for (int32 Row : {0, 1})
                {
                    if (Random.FRand() < (Row ? .18f : .32f)) continue;
                    const double Offset = Row ? Random.FRandRange(1620.f, 2500.f) : Random.FRandRange(765.f, 1210.f);
                    const double Ground = -8. + (Offset-475.) / 6025. * (Side > 0 ? 468. : 288.);
                    const double Scale = Random.FRandRange(1.35f, 2.35f);
                    const double Height = Scale * Random.FRandRange(.88f, 1.24f);
                    const FRotator Rotation(0., Random.FRandRange(0.f, 360.f), 0.);
                    Trees->AddInstance(FTransform(Rotation, Point(I, Side*Offset, Ground-9.),
                                                  FVector(Scale, Scale, Height)));
                }
            }
            if (Side < 0)
            {
                const FVector Start = Point(I,-534,76);
                const FVector End = Point(I+1,-534,76);
                Timber->AddInstance(FTransform(FQuat::Identity, Start - FVector(0,0,30), FVector(.12,.12,1.15)));
                for (int32 Level : {0, -35})
                {
                    Timber->AddInstance(FTransform((End-Start).Rotation(), (Start+End)*.5 + FVector(0,0,Level),
                                                  FVector((End-Start).Size()/100., .08, .11)));
                }
            }
        }
    }
    if (bCourse) return;
    Asphalt.Finish(Mesh, 0, FColor(68, 69, 70), TEXT("/Game/RoadKit/Asphalt"));
    Paint.Finish(Mesh, 1, FColor(236, 232, 214));
    Verge.Finish(Mesh, 2, FColor(135, 148, 79), TEXT("/Game/RoadKit/Grass"));
    if (bSurvey)
    {
        Kerb.Finish(Mesh, 3, FColor(136, 136, 132));
        Gutter.Finish(Mesh, 4, FColor(69, 71, 72));
    }
    else Gravel.Finish(Mesh, 3, FColor(163, 147, 122));
    if (bSmoke)
    {
        UE_LOG(LogTemp, Display, TEXT("OBU2 road materials: %s %s rocks=%d trees=%d"),
               *GetNameSafe(Mesh->GetMaterial(0)), *GetNameSafe(Mesh->GetMaterial(2)),
               Rocks ? Rocks->GetInstanceCount() : 0, Trees ? Trees->GetInstanceCount() : 0);
    }
}
