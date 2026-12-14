#include "RideStage.h"
#include "Components/InstancedStaticMeshComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Components/PointLightComponent.h"
#include "Engine/StaticMesh.h"
#include "Engine/Texture2D.h"
#include "HAL/PlatformFile.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "Misc/PackageName.h"
#include "ProceduralMeshComponent.h"
#include "TextureResource.h"
#if WITH_EDITOR
#include "AssetRegistry/AssetRegistryModule.h"
#include "UObject/Package.h"
#endif

namespace
{
struct FRiderVertex
{
    float X, Y, Z;
    uint32 Tint;
    int8 NX, NY, NZ, Bone;
};
struct FSurveyVertex
{
    float X, Y, Z, U, V;
};
struct FPlanting
{
    float X, Y, Z, Height, Radius;
    int32 Start, End, Fir;
};
static_assert(sizeof(FPlanting) == 32);

template<class T>
T* Kit(const TCHAR* Name)
{
    const FString Root = FString(TEXT("/Game/RoadKit/")) + Name;
    return FPackageName::DoesPackageExist(Root) ?
        LoadObject<T>(nullptr, *(Root + TEXT(".") + Name)) : nullptr;
}

void Plant(UProceduralMeshComponent* Parent, UStaticMesh* Asset, const TArray<FTransform>& Instances,
           const TCHAR* Leaves)
{
    if (!Asset || Instances.IsEmpty()) return;
    auto* Stand = NewObject<UInstancedStaticMeshComponent>(Parent->GetOwner());
    Stand->SetupAttachment(Parent);
    Stand->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    Stand->SetCanEverAffectNavigation(false);
    Stand->SetStaticMesh(Asset);
    if (Leaves)
    {
        if (auto* Material = Kit<UMaterialInterface>(Leaves))
            for (int32 I = 0; I < Stand->GetNumMaterials(); ++I)
            {
                const FString Slot = GetNameSafe(Stand->GetMaterial(I));
                if (Slot.Contains(TEXT("leaves")) || Slot.Contains(TEXT("twig"))) Stand->SetMaterial(I, Material);
            }
    }
    Stand->SetCullDistances(17000, 25000);
    Stand->AddInstances(Instances, false, false, false);
    Stand->RegisterComponent();
}
FIntPoint Cell(const FVector& Position)
{
    return FIntPoint(FMath::FloorToInt(Position.X / 400.), FMath::FloorToInt(Position.Y / 400.));
}
static_assert(sizeof(FRiderVertex) == 20 && sizeof(FSurveyVertex) == 20);

// All fields are fixed-width little-endian. Read without assuming alignment.
template<typename T>
T Field(const TArray<uint8>& Data, int32 At)
{
    T Value;
    FMemory::Memcpy(&Value, Data.GetData() + At, sizeof(T));
    return Value;
}

struct FGroup
{
    TArray<FVector> Points, Normals;
    TArray<FColor> Colors;
    TArray<FVector2D> Surface;
    TArray<int32> Indices;

    void Append(const FVector& Point, const FVector& Normal, const FRiderVertex& Vertex)
    {
        Points.Add(Point);
        Normals.Add(Normal);
        const uint32 C = Vertex.Tint;
        const FColor RGB(uint8(C >> 16), uint8(C >> 8), uint8(C));
        FLinearColor Albedo = FLinearColor::FromSRGBColor(RGB);
        const bool bSkin = (C & 0x40000000) != 0;
        if (bSkin)
        {
            // Warm recesses and a softer falloff under the sleeves and chin.
            const float Occlusion = .92f + .08f * float(Normal.Z);
            Albedo *= FLinearColor(Occlusion, Occlusion * .95f, Occlusion * .91f);
        }
        Colors.Add(Albedo.ToFColor(false));
        // UV0 carries metallic and roughness. Respect the Garage material bits.
        if (Vertex.Bone == 15 && (C & 0x20000000)) Surface.Emplace(.63, .09);
        else if (Vertex.Bone == 15 && (C & 0x80000000)) Surface.Emplace(.18, .19);
        else if (C & 0x10000000 || Vertex.Bone >= 27) Surface.Emplace(.86, .24);
        else if (bSkin) Surface.Emplace(0, .47);
        else if (Vertex.Bone == 4 || (Vertex.Bone >= 6 && Vertex.Bone <= 8))
            Surface.Emplace(.28, .32);
        else Surface.Emplace(0, .76);
    }

    void Triangle()
    {
        const int32 I = Points.Num() - 3;
        const FVector Face = FVector::CrossProduct(Points[I+2]-Points[I], Points[I+1]-Points[I]);
        const bool Reverse = FVector::DotProduct(Face, Normals[I] + Normals[I+1] + Normals[I+2]) < 0;
        Indices.Append({I, I + (Reverse ? 2 : 1), I + (Reverse ? 1 : 2)});
    }
};
}

ARideStage::ARideStage()
{
    SetRootComponent(CreateDefaultSubobject<USceneComponent>(TEXT("Origin")));
    Cyclist = CreateDefaultSubobject<USceneComponent>(TEXT("Cyclist"));
    Cyclist->SetupAttachment(GetRootComponent());
    // Broad sky bounce on the rider. Keep it off the street and the scan
    // so it does not paint a moving pool of light onto the course.
    auto* Bounce = CreateDefaultSubobject<UPointLightComponent>(TEXT("RiderFill"));
    Bounce->SetupAttachment(Cyclist);
    Bounce->SetRelativeLocation(FVector(142, 56, 205));
    Bounce->SetLightingChannels(false, true, false);
    Bounce->SetCastShadows(false);
    Bounce->SetIntensityUnits(ELightUnits::Candelas);
    Bounce->SetIntensity(2.4f);
    Bounce->SetSourceRadius(42.f);
    Bounce->SetAttenuationRadius(365.f);
    Bounce->SetSpecularScale(.28f);
    FParse::Value(FCommandLine::Get(), TEXT("UltraData="), Directory);
}

#if WITH_EDITOR
UTexture2D* ARideStage::PreparePortraitTexture(UTexture2D* Preview, bool bNormal)
{
    // Creator's transient preview textures have no persistent source. Give
    // each local bake its own package, metadata and rebuildable source mip.
    if (!Preview || Preview->GetPackage() != GetTransientPackage()) return nullptr;
    Preview->BlockOnAnyAsyncBuild();
    FTexturePlatformData* Platform = Preview->GetPlatformData();
    if (!Platform || Platform->PixelFormat != PF_B8G8R8A8 || Platform->Mips.IsEmpty()) return nullptr;
    auto& Mip = Platform->Mips[0];
    if (Mip.BulkData.IsLocked() || Mip.BulkData.GetBulkDataSize() != int64(Mip.SizeX)*Mip.SizeY*4) return nullptr;
    const FString Name = bNormal ? TEXT("SprinterNormal") : TEXT("SprinterColor");
    const FString Path = TEXT("/Game/Ride/") + Name;
    if (FPackageName::DoesPackageExist(Path)) return nullptr;
    UPackage* Package = CreatePackage(*Path);
    auto* Result = NewObject<UTexture2D>(Package, *Name, RF_Public | RF_Standalone | RF_Transactional);
    Result->SRGB = !bNormal;
    Result->CompressionSettings = bNormal ? TC_Normalmap : TC_Default;
    const uint8* Data = static_cast<const uint8*>(Mip.BulkData.LockReadOnly());
    if (Data) Result->Source.Init(Mip.SizeX, Mip.SizeY, 1, 1, TSF_BGRA8, Data);
    Mip.BulkData.Unlock();
    if (!Result->Source.IsValid()) return nullptr;
    FAssetRegistryModule::AssetCreated(Result);
    Result->MarkPackageDirty();
    Result->PostEditChange();
    return Result;
}
#endif

bool ARideStage::Read(uint32 ID, const char* Magic, int64 Limit, TArray<uint8>& Bytes) const
{
    if (!ID || Directory.IsEmpty()) return false;
    // The host chooses one private directory at launch. Frame data can only
    // select numeric IDs in that directory, never paths or engine packages.
    const FString Path = Directory / LexToString(ID);
    // These are private host files outside the game's cooked filesystem.
    TUniquePtr<IFileHandle> File(IPlatformFile::GetPlatformPhysical().OpenRead(*Path));
    if (!File) return false;
    const int64 Size = File->Size();
    if (Size < 12 || Size > Limit) return false;
    Bytes.SetNumUninitialized(int32(Size));
    return File->Read(Bytes.GetData(), Size) && (!Magic || FMemory::Memcmp(Bytes.GetData(), Magic, 4) == 0);
}

UProceduralMeshComponent* ARideStage::Section(USceneComponent* Parent)
{
    auto* Part = NewObject<UProceduralMeshComponent>(this);
    Part->SetupAttachment(Parent);
    Part->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    Part->SetCanEverAffectNavigation(false);
    Part->RegisterComponent();
    return Part;
}

bool ARideStage::LoadRider()
{
    if (Face) { Face->DestroyComponent(); Face = nullptr; }
    for (auto Part : Parts) if (Part) Part->DestroyComponent();
    Parts.Reset();
    Seams.Reset();
    BendEdges.Reset();
    TArray<uint8> Data;
    if (!Read(RigID, "RIG1", 60000012, Data)) return false;
    const uint32 Count = Field<uint32>(Data, 4);
    const uint32 Bike = Field<uint32>(Data, 8);
    if (!Bike || Bike >= Count || Count % 3 || Bike % 3 || Count > 3000000 || Data.Num() != 12 + int32(Count)*20)
        return false;
    auto* Material = LoadObject<UMaterialInterface>(nullptr, TEXT("/Game/Ride/Cyclist.Cyclist"));
    if (!Material) return false;
    UStaticMesh* Head = FPackageName::DoesPackageExist(TEXT("/Game/Ride/Sprinter"))
        ? LoadObject<UStaticMesh>(nullptr, TEXT("/Game/Ride/Sprinter.Sprinter")) : nullptr;
    bool bUseHead = false;
    FColor SkinColor(216, 135, 85);
    // Keep rigid parts in joint space. Only the small set of triangles that
    // cross the knee, elbow or waist rings require CPU skinning each frame.
    TArray<FGroup> Groups;
    Groups.SetNum(33);
    for (int32 I = 12; I < Data.Num(); I += 60)
    {
        const auto V = Field<FRiderVertex>(Data, I);
        if (V.Bone == 5 && (V.Tint & 0x40000000))
            SkinColor = FColor(uint8(V.Tint >> 16), uint8(V.Tint >> 8), uint8(V.Tint));
        if (Head && V.Bone == 15 && (V.Tint & 0x02000000))
        {
            bUseHead = true;
            continue;
        }
        const int32 Joint = (V.Bone == Field<FRiderVertex>(Data, I+20).Bone &&
                             V.Bone == Field<FRiderVertex>(Data, I+40).Bone) ? V.Bone - 4 : 32;
        if (Joint < 0 || Joint > 32) return false;
        FGroup& Group = Groups[Joint];
        for (int32 K = 0; K < 3; ++K)
        {
            const auto Vertex = Field<FRiderVertex>(Data, I + 20*K);
            const int32 Bone = Vertex.Bone - 4;
            if (Bone < 0 || Bone >= 32) return false;
            FVector P = FVector(-Vertex.Z, Vertex.X, Vertex.Y) * 100.;
            if (P.ContainsNaN() || P.SizeSquared() > 1000.*1000.) return false;
            FVector N = FVector(-Vertex.NZ, Vertex.NX, Vertex.NY).GetSafeNormal();
            if (Joint == 32)
            {
                Seams.Add({P, N, Bone});
                P = Target[Bone].TransformPosition(P);
                N = Target[Bone].TransformVectorNoScale(N);
            }
            Group.Append(P, N, Vertex);
        }
        Group.Triangle();
    }
    // Split only edges that bend between two bones. Keep the two ends of
    // each ring unchanged, including the shared ring through the joint.
    FGroup& Skin = Groups[32];
    if (Seams.Num() > 90000) return false;
    auto Midpoint = [&](int32 A, int32 B)
    {
        BendEdges.Emplace(A, B);
        const FVector P = (Skin.Points[A] + Skin.Points[B]) * .5;
        const FVector N = (Skin.Normals[A] + Skin.Normals[B]).GetSafeNormal();
        const FColor Color = Skin.Colors[A];
        const FVector2D Surface = Skin.Surface[A];
        Skin.Colors.Add(Color);
        Skin.Surface.Add(Surface);
        Skin.Normals.Add(N);
        return Skin.Points.Add(P);
    };
    const TArray<int32> Edges = MoveTemp(Skin.Indices);
    for (int32 I = 0; I < Edges.Num(); I += 3)
    {
        int32 A = Edges[I], B = Edges[I+1], C = Edges[I+2];
        if (Seams[A].Joint == Seams[B].Joint) { Swap(A,C); Swap(B,C); }
        else if (Seams[A].Joint == Seams[C].Joint) { Swap(A,B); Swap(B,C); }
        const int32 M = Midpoint(A,B), N = Midpoint(A,C);
        Skin.Indices.Append({A,M,N, M,B,C, M,C,N});
    }
    Parts.SetNum(33);
    for (int32 I = 0; I < Groups.Num(); ++I)
    {
        const auto& G = Groups[I];
        if (G.Points.IsEmpty()) continue;
        auto* Part = Section(Cyclist);
        Part->SetLightingChannels(true, true, false);
        Part->SetMaterial(0, Material);
        Part->CreateMeshSection(0, G.Points, G.Indices, G.Normals, G.Surface, G.Colors, {}, false);
        Parts[I] = Part;
    }
    Positions.SetNum(Skin.Points.Num());
    Normals.SetNum(Skin.Points.Num());
    if (bUseHead)
    {
        Face = NewObject<UStaticMeshComponent>(this);
        Face->SetupAttachment(Cyclist);
        Face->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Face->SetCanEverAffectNavigation(false);
        Face->SetStaticMesh(Head);
        Face->SetLightingChannels(true, true, false);
        if (auto* Complexion = Face->CreateDynamicMaterialInstance(0))
        {
            const FLinearColor Color = FLinearColor::FromSRGBColor(SkinColor);
            Complexion->SetVectorParameterValue(TEXT("SkinTint"),
                FLinearColor(Color.R * 3.2f, Color.G * 5.8f, Color.B * 10.f));
        }
        Face->RegisterComponent();
        UE_LOG(LogTemp, Display, TEXT("ULTRA MetaHuman: fitted head on joint 11"));
    }
    UE_LOG(LogTemp, Display, TEXT("ULTRA rig: bike=%u rider=%u triangles, seam points=%d"),
           Bike/3, (Count-Bike)/3, Seams.Num());
    return true;
}

void ARideStage::Apply(uint32 Rig, uint32 Page, const FRideJoint* Pose, double Time, ERideWorld World)
{
    const bool bNew = RigID != Rig || Time - LastPose > .15;
    for (int32 I = 0; I < 32; ++I)
    {
        Previous[I] = bNew ? Pose[I].Transform() : Target[I];
        Target[I] = Pose[I].Transform();
    }
    BlendDuration = bNew ? 0. : FMath::Clamp(Time - LastPose, .001, .05);
    LastPose = Time;
    if (RigID != Rig)
    {
        RigID = Rig;
        bRigLoaded = LoadRider();
    }
    if (Page != PageID) RequestPage(Page);
    if (Pending.Num())
    {
        AddTile(Pending.Pop(EAllowShrinking::No), World);
        if (Pending.IsEmpty()) UE_LOG(LogTemp, Display, TEXT("ULTRA survey: tiles=%d triangles=%lld"), Tiles.Num(), IndexCount/3);
    }
}

void ARideStage::Animate(const FTransform& WorldPose, double Time)
{
    if (Backdrop)
    {
        const auto P = WorldPose.GetLocation();
        Tiles.FindChecked(Backdrop)->SetWorldLocation(FVector(P.X, P.Y, 0));
    }
    if (!Ready()) return;
    Cyclist->SetWorldTransform(WorldPose);
    const double Alpha = BlendDuration > 0 ? FMath::Clamp((Time-LastPose)/BlendDuration, 0., 1.) : 1.;
    FTransform Joints[32];
    for (int32 I = 0; I < 32; ++I)
    {
        Joints[I].Blend(Previous[I], Target[I], Alpha);
        if (Parts[I]) Parts[I]->SetRelativeTransform(Joints[I]);
    }
    if (Face)
    {
        const FTransform Fit(FQuat::Identity, FVector(-.35, 0, .28), FVector(.96, .93, .95));
        Face->SetRelativeTransform(Fit * Joints[11]);
    }
    if (!Parts[32]) return;
    for (int32 I = 0; I < Seams.Num(); ++I)
    {
        const auto& Source = Seams[I];
        const auto& Bone = Joints[Source.Joint];
        Positions[I] = Bone.TransformPosition(Source.Point);
        Normals[I] = Bone.TransformVectorNoScale(Source.Normal);
    }
    for (int32 I = 0; I < BendEdges.Num(); ++I)
    {
        const auto Edge = BendEdges[I];
        const FVector& A = Normals[Edge.X];
        const FVector& B = Normals[Edge.Y];
        // Cubic Hermite midpoint with each tangent projected onto its skin
        // plane. It rounds the elbow and kneecap as they flex under load.
        const FVector D = Positions[Edge.Y] - Positions[Edge.X];
        Positions[Seams.Num()+I] = Positions[Edge.X] + D*.5 +
            (B*FVector::DotProduct(D,B) - A*FVector::DotProduct(D,A))*.125;
        Normals[Seams.Num()+I] = (A+B).GetSafeNormal();
    }
    Parts[32]->UpdateMeshSection(0, Positions, Normals, {}, {}, {});
}

void ARideStage::RequestPage(uint32 ID)
{
    PageID = ID;
    Pending.Reset();
    Attribution.Reset();
    TArray<uint8> Data;
    TArray<uint32> Keys;
    if (Read(ID, "MAP1", 65536 + 32*4 + 12, Data))
    {
        const uint32 Count = Field<uint32>(Data, 4), Length = Field<uint32>(Data, 8);
        if (Count > 0 && Count <= 32 && Length <= 65536 && Data.Num() == 12 + int32(Count*4 + Length))
        {
            for (uint32 I = 0; I < Count; ++I) Keys.AddUnique(Field<uint32>(Data, 12 + I*4));
            const FUTF8ToTCHAR Text(reinterpret_cast<const ANSICHAR*>(Data.GetData()+12+Count*4), Length);
            Attribution = FString(Text.Length(), Text.Get());
        }
    }

    // Only retire tiles that left the page. Unchanged texture objects survive
    // the host's periodic nearest-first paging and route seeks.
    ExpectedTiles = Keys.Num();
    for (auto It = Tiles.CreateIterator(); It; ++It)
    {
        if (Keys.Contains(It.Key())) continue;
        if (Backdrop == It.Key()) Backdrop = 0;
        const FSize Size = Sizes.FindAndRemoveChecked(It.Key());
        Heights.Remove(It.Key());
        Pixels -= Size.Pixels;
        IndexCount -= Size.Indices;
        VertexCount -= Size.Vertices;
        TArray<USceneComponent*> Children;
        It.Value()->GetChildrenComponents(false, Children);
        for (auto* Child : Children) Child->DestroyComponent();
        It.Value()->DestroyComponent();
        It.RemoveCurrent();
    }
    for (int32 I = Keys.Num()-1; I >= 0; --I)
        if (!Tiles.Contains(Keys[I])) Pending.Add(Keys[I]);
}

// Aerial surveys reduce foliage to broad, irregular shells. Restrict additional
// close-up foliage to stretches with elevated geometry beside the GPX. These
// are inferred verge plantings, not individually surveyed tree locations.
bool ARideStage::HasCover(const FVector& Roadside) const
{
    const FIntPoint Key = Cell(Roadside);
    for (const auto& Tile : Heights)
    {
        if (const float* Top = Tile.Value.Find(Key))
        {
            const double Height = *Top - Roadside.Z;
            if (Height > 240 && Height < 1750) return true;
        }
    }
    return false;
}

void ARideStage::AddGeometry(uint32 ID, ERideWorld World, const TArray<uint8>& Data)
{
    if (Data.Num() < 16) return;
    const int32 V = Field<int32>(Data, 4);
    const bool bBackdrop = Field<uint32>(Data, 8) == 1;
    const int32 Trees = Field<int32>(Data, 12);
    if (V < 3 || V % 3 || V > 1500000 || V + VertexCount > 6000000 ||
        Trees < 0 || Trees > 8192 || Data.Num() != 16 + V*20 + Trees*32 || (bBackdrop && Backdrop)) return;

    UStaticMesh* Assets[] = {Trees ? Kit<UStaticMesh>(TEXT("Tree")) : nullptr,
                             Trees ? Kit<UStaticMesh>(TEXT("Fir")) : nullptr};
    TArray<FTransform> Instances[2];
    TArray<FIntPoint> Skip;
    int32 End = 0;
    for (int32 I = 0; I < Trees; ++I)
    {
        const auto T = Field<FPlanting>(Data, 16 + V*20 + I*32);
        const FVector P(-T.Z, T.X, T.Y);
        if (P.ContainsNaN() || P.GetAbsMax() > 11000000. || !(T.Height > 0 && T.Height < 150) ||
            !(T.Radius > 0 && T.Radius < 100) || T.Fir < 0 || T.Fir > 1 || T.Start < End ||
            T.End <= T.Start || T.End > V || T.Start % 3 || T.End % 3) return;
        End = T.End;
        if (auto* Asset = Assets[T.Fir])
        {
            const FBox Box = Asset->GetBoundingBox();
            const auto Extent = Box.GetSize();
            if (Extent.GetMin() <= 0.) continue;
            const double Width = T.Radius * 200. / FMath::Max(Extent.X, Extent.Y);
            const double Height = T.Height * 100. / Extent.Z;
            const FRotator Rotation(0., FMath::Fmod(P.X*73.+P.Y*109., 360.), 0.);
            Instances[T.Fir].Emplace(Rotation, P * 100. - FVector(0,0,Box.Min.Z*Height+10.),
                                     FVector(Width, Width, Height));
            Skip.Emplace(T.Start, T.End);
        }
    }

    // Each batch uses one material. The host supplies the exact contact faces,
    // including bridge decks and gaps in building footprints.
    enum { Detail, Relief, Pavement, Water, Ground, Count };
    FGroup Groups[Count];
    const bool bMap = World == ERideWorld::Route || World == ERideWorld::Roam;
    int32 Tree = 0;
    for (int32 I = 0; I < V; I += 3)
    {
        if (Tree < Skip.Num() && I == Skip[Tree].X)
        {
            I = Skip[Tree++].Y - 3;
            continue;
        }
        const int32 Offset = 16 + I*20;
        const auto First = Field<FRiderVertex>(Data, Offset);
        const uint32 C = First.Tint & 0xFFFFFF;
        const bool bWater = (bBackdrop && First.Bone == 3) || (bMap && (First.Tint & 0x08000000));
        const bool bStreet = bMap && (C == 0x5c6572 || C == 0x6a727b || C == 0x707681 || C == 0x81858a);
        const bool bVerge = First.Bone == -2 && World != ERideWorld::Midnight && World != ERideWorld::Ember;
        const int32 Type = bWater ? Water : (First.Bone == -1 || bStreet) ? Pavement : bVerge ? Ground :
            (First.Bone == -2 || bMap || bBackdrop || World == ERideWorld::Canyon ||
             World == ERideWorld::Ember || World == ERideWorld::Dunes) ? Relief : Detail;
        auto& Group = Groups[Type];
        FColor RGB(uint8(C >> 16), uint8(C >> 8), uint8(C));
        if (bBackdrop && bWater)
            RGB = World == ERideWorld::Fjord ? FColor(23,105,126) : FColor(13,152,177);
        FColor Color = FLinearColor::FromSRGBColor(RGB).ToFColor(false);
        // The alpha channel is emissive gain. Preserve dark tower facades
        // and basalt so only signage, hot fissures and lanterns bloom.
        Color.A = 0;
        if (World == ERideWorld::Midnight && FMath::Max3(RGB.R, RGB.G, RGB.B) > 195) Color.A = 122;
        else if (World == ERideWorld::Ember && RGB.R > 227 && RGB.B < 100) Color.A = 192;
        else if (World == ERideWorld::Blossom && (C == 0xffbf55 || C == 0xff8151)) Color.A = 93;
        else if (bWater) Color.A = 10;

        for (int32 J = 0; J < 3; ++J)
        {
            const auto Vertex = Field<FRiderVertex>(Data, Offset + J*20);
            const FVector P(-Vertex.Z, Vertex.X, Vertex.Y);
            if (P.ContainsNaN() || P.GetAbsMax() > 11000000.) return;
            FVector N = FVector(-Vertex.NZ, Vertex.NX, Vertex.NY).GetSafeNormal();
            if (bBackdrop && !bWater && World != ERideWorld::Midnight)
            {
                const FVector Range = FVector(-P.X, -P.Y, P.Size2D()).GetSafeNormal();
                N = (N*.23 + Range).GetSafeNormal();
            }
            Group.Points.Add(P * 100.);
            Group.Normals.Add(N);
            Group.Colors.Add(Color);
            const double Scale = Type == Pavement ? 4.04 : bWater ? 11. : bBackdrop ? 48. : 3.2;
            const FVector2D Plane = FMath::Abs(N.Z) > .54 ? FVector2D(P.X, P.Y) :
                FVector2D(FMath::Abs(N.X) > FMath::Abs(N.Y) ? P.Y : P.X, P.Z);
            Group.Surface.Add(Plane / Scale);
        }
        Group.Triangle();
    }

    auto* Plain = LoadObject<UMaterialInterface>(nullptr, TEXT("/Game/Ride/Course.Course"));
    if (!Plain) return;
    auto* Part = Section(GetRootComponent());
    if (bBackdrop)
    {
        Backdrop = ID;
        Part->SetCastShadow(false);
    }
    const TCHAR* Soil = World == ERideWorld::Alpine ? TEXT("Snow") :
        (World == ERideWorld::Canyon || World == ERideWorld::Dunes) ? TEXT("Sand") : TEXT("Grass");
    const TCHAR* Packages[] = {nullptr, TEXT("/Game/Ride/Relief"), TEXT("/Game/RoadKit/Asphalt"), TEXT("/Game/Ride/Tide"), nullptr};
    for (int32 K = 0; K < Count; ++K)
    {
        const FGroup& G = Groups[K];
        if (G.Points.IsEmpty()) continue;
        UMaterialInterface* Material = K == Ground ? Kit<UMaterialInterface>(Soil) : nullptr;
        if (Packages[K] && FPackageName::DoesPackageExist(Packages[K]))
            Material = LoadObject<UMaterialInterface>(nullptr,
                *(FString(Packages[K]) + TEXT(".") + FPackageName::GetShortName(Packages[K])));
        Part->SetMaterial(K, Material ? Material : Plain);
        Part->CreateMeshSection(K, G.Points, G.Indices, G.Normals, G.Surface, G.Colors, {}, false);
    }
    Plant(Part, Assets[0], Instances[0], World == ERideWorld::Blossom ? TEXT("Petals") : nullptr);
    Plant(Part, Assets[1], Instances[1], World == ERideWorld::Alpine ? TEXT("Frost") : nullptr);
    Tiles.Add(ID, Part);
    Sizes.Add(ID, FSize{0, V, V});
    VertexCount += V;
    IndexCount += V;
}

void ARideStage::AddTile(uint32 ID, ERideWorld World)
{
    TArray<uint8> Data;
    if (!Read(ID, nullptr, 212000000, Data)) return;
    if (FMemory::Memcmp(Data.GetData(), "GEO1", 4) == 0) return AddGeometry(ID, World, Data);
    if (Data.Num() < 20 || FMemory::Memcmp(Data.GetData(), "TIL1", 4) != 0) return;
    const int32 V = Field<int32>(Data, 4), N = Field<int32>(Data, 8);
    const int32 W = Field<int32>(Data, 12), H = Field<int32>(Data, 16);
    if (W < 1 || H < 1 || W > 4096 || H > 4096 || V < 3 || N < 3 || N % 3 ||
        V + VertexCount > 6000000 || N + IndexCount > 6000000 ||
        W*H + Pixels > 128*1024*1024 || Data.Num() != 20 + V*20 + N*4 + W*H*4) return;

    TArray<FVector> P, Norm;
    TArray<FVector2D> UV;
    TArray<int32> Indices;
    P.Reserve(V);
    UV.Reserve(V);
    Norm.SetNumZeroed(V);
    for (int32 I = 0; I < V; ++I)
    {
        const auto Point = Field<FSurveyVertex>(Data, 20 + 20*I);
        FVector Position(-Point.Z, Point.X, Point.Y);
        if (Position.ContainsNaN() || Position.GetAbsMax() > 1000000. ||
            !(Point.U >= 0 && Point.U <= 1 && Point.V >= 0 && Point.V <= 1)) return;
        P.Add(Position * 100.);
        UV.Emplace(Point.U, Point.V);
    }
    Indices.SetNumUninitialized(N);
    FMemory::Memcpy(Indices.GetData(), Data.GetData()+20+20*V, N*4);
    for (int32 I = 0; I < N; I += 3)
    {
        const int32 A = Indices[I], B = Indices[I+1], C = Indices[I+2];
        if (!P.IsValidIndex(A) || !P.IsValidIndex(B) || !P.IsValidIndex(C)) return;
        const FVector AreaNormal = FVector::CrossProduct(P[C] - P[A], P[B] - P[A]);
        Norm[A] += AreaNormal;
        Norm[B] += AreaNormal;
        Norm[C] += AreaNormal;
    }
    for (auto& Direction : Norm) Direction.Normalize();

    auto* Parent = LoadObject<UMaterialInterface>(nullptr, TEXT("/Game/Ride/Survey.Survey"));
    if (!Parent) return;
    TConstArrayView64<uint8> Image(Data.GetData() + 20 + V*20 + N*4, W*H*4);
    auto* Atlas = UTexture2D::CreateTransient(W, H, PF_R8G8B8A8, NAME_None, Image);
    if (!Atlas) return;
    Atlas->SRGB = true;
    Atlas->AddressX = TA_Clamp;
    Atlas->AddressY = TA_Clamp;
    Atlas->UpdateResource();
    auto* Part = Section(GetRootComponent());
    auto* Surface = UMaterialInstanceDynamic::Create(Parent, Part);
    Surface->SetTextureParameterValue(TEXT("Atlas"), Atlas);
    Part->SetMaterial(0, Surface);
    Part->CreateMeshSection(0, P, Indices, Norm, UV, {}, {}, false);
    Tiles.Add(ID, Part);
    auto& Peaks = Heights.Add(ID);
    for (const FVector& Point : P)
    {
        float& Peak = Peaks.FindOrAdd(Cell(Point), float(Point.Z));
        Peak = FMath::Max(Peak, float(Point.Z));
    }
    Sizes.Add(ID, FSize{W*H, V, N});
    Pixels += W*H;
    VertexCount += V;
    IndexCount += N;
}
