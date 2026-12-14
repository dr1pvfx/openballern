#pragma once

#include "CoreMinimal.h"
#include "GameFramework/Actor.h"
#include "RideWorld.h"
#include "RideStage.generated.h"

class UProceduralMeshComponent;
class UStaticMeshComponent;
class UTexture2D;

// Translations in tenths of a millimetre, unit quaternions in signed Q15.
// The complete pose and road still fit one 2 KiB local datagram.
struct FRideJoint
{
    int16 P[3], Q[4];
    FQuat Rotation() const { return FQuat(Q[0], Q[1], Q[2], Q[3]) * (1. / 32767.); }
    FTransform Transform() const
    {
        return FTransform(Rotation().GetNormalized(), FVector(P[0], P[1], P[2]) * .01);
    }
};

UCLASS()
class ARideStage : public AActor
{
    GENERATED_BODY()

public:
    ARideStage();
#if WITH_EDITOR
    // Called only during the local MetaHuman preparation commandlet.
    UFUNCTION(BlueprintCallable, Category = "ULTRA")
    static UTexture2D* PreparePortraitTexture(UTexture2D* Preview, bool bNormal);
#endif
    void Apply(uint32 Rig, uint32 Page, const FRideJoint* Pose, double Time, ERideWorld World);
    void Animate(const FTransform& WorldPose, double Time);
    bool Surveyed() const { return Tiles.Num() > 0; }
    bool Ready() const { return RigID && bRigLoaded; }
    bool PageReady() const { return Surveyed() && Pending.IsEmpty() && Tiles.Num() == ExpectedTiles; }
    bool HasFace() const { return Face != nullptr; }
    bool HasCover(const FVector& Roadside) const;
    const FString& Credit() const { return Attribution; }

private:
    FString Directory, Attribution;
    uint32 RigID = 0, PageID = 0;
    uint32 Backdrop = 0;
    int32 ExpectedTiles = 0;
    bool bRigLoaded = false;
    double LastPose = 0., BlendDuration = 0.;
    FTransform Previous[32], Target[32];

    UPROPERTY()
    TObjectPtr<USceneComponent> Cyclist;
    UPROPERTY()
    TObjectPtr<UStaticMeshComponent> Face;
    UPROPERTY()
    TArray<TObjectPtr<UProceduralMeshComponent>> Parts;
    UPROPERTY()
    TMap<uint32, TObjectPtr<UProceduralMeshComponent>> Tiles;

    struct FSkinPoint
    {
        FVector Point, Normal;
        int32 Joint;
    };
    TArray<FSkinPoint> Seams;
    TArray<FIntPoint> BendEdges;
    TArray<FVector> Positions, Normals;
    TArray<uint32> Pending;
    int64 Pixels = 0, VertexCount = 0, IndexCount = 0;
    struct FSize { int32 Pixels, Vertices, Indices; };
    TMap<uint32, FSize> Sizes;
    TMap<uint32, TMap<FIntPoint, float>> Heights;

    bool Read(uint32 ID, const char* Magic, int64 Limit, TArray<uint8>& Bytes) const;
    bool LoadRider();
    void RequestPage(uint32 ID);
    void AddTile(uint32 ID, ERideWorld World);
    void AddGeometry(uint32 ID, ERideWorld World, const TArray<uint8>& Data);
    UProceduralMeshComponent* Section(USceneComponent* Parent);
};
