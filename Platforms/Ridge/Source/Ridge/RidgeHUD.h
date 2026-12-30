#pragma once

#include "CoreMinimal.h"
#include "CanvasItem.h"
#include "Engine/Canvas.h"
#include "Engine/Engine.h"
#include "Styling/CoreStyle.h"

// Supplied by the ride host. Drawing the HUD never advances the ride or the clock.
struct FRidgeHUDState
{
    float Watts = 0, SpeedMPS = 0, RPM = 0, GradePercent = 0;
    float DistanceM = 0, ElapsedS = 0, LapLengthM = 0;
    bool bPaused = false, bTrainer = false, bWaiting = false;
};

namespace RidgeHUD
{
inline const FLinearColor Ink(.006f, .008f, .012f, .87f);
inline const FLinearColor Paper(.96f, .95f, .91f);
inline const FLinearColor Silver(.62f, .68f, .73f);
inline const FLinearColor Orange(1.f, .13f, .025f);

struct FInstruments
{
    UCanvas& Canvas;
    float Scale;

    void Rect(float X, float Y, float Width, float Height, FLinearColor Color) const
    {
        FCanvasTileItem Tile(FVector2D(X, Y) * Scale, FVector2D(Width, Height) * Scale, Color);
        Tile.BlendMode = SE_BLEND_Translucent;
        Canvas.DrawItem(Tile);
    }

    void Label(float X, float Y, const FString& Text, float Points, FLinearColor Color,
               FName Face = TEXT("Bold")) const
    {
        // Canvas needs a runtime UFont to select its text shader. Use Slate's
        // composite typeface at the final point size for sharp Retina numerals.
        FCanvasTextStringViewItem Item(FVector2D(X, Y) * Scale, Text, UEngine::GetLargeFont(), Color);
        Item.SlateFontInfo = FCoreStyle::GetDefaultFontStyle(Face, Points * Scale);
        Item.bCentreX = Item.bCentreY = true;
        Canvas.DrawItem(Item);
    }

    // One closed lap sampled at uniform distances, including the finish.
    void Profile(float X, float Y, TConstArrayView<float> Heights, float Fraction) const
    {
        if (Heights.Num() < 2) return;
        float Low = Heights[0], High = Low;
        for (float H : Heights)
        {
            Low = FMath::Min(Low, H);
            High = FMath::Max(High, H);
        }
        const float Relief = 36.f / FMath::Max(1.f, High - Low);
        auto Point = [&](float T)
        {
            const float Pos = T * (Heights.Num() - 1);
            const int32 I = FMath::Min(FMath::FloorToInt(Pos), Heights.Num() - 2);
            const float H = FMath::Lerp(Heights[I], Heights[I+1], Pos - I);
            return FVector2D(X + T * 280, Y - 5 - (H - Low) * Relief);
        };

        // Bound draw cost independently of the resolution of the route file.
        constexpr int32 Steps = 140;
        TArray<FCanvasUVTri> Mesh;
        Mesh.Reserve(Steps * 4);
        auto Triangle = [&](FVector2D A, FVector2D B, FVector2D C, FLinearColor CA, FLinearColor CB, FLinearColor CC)
        {
            FCanvasUVTri& Tri = Mesh.AddDefaulted_GetRef();
            Tri.V0_Pos = A * Scale;
            Tri.V1_Pos = B * Scale;
            Tri.V2_Pos = C * Scale;
            Tri.V0_Color = CA;
            Tri.V1_Color = CB;
            Tri.V2_Color = CC;
        };
        const FLinearColor Base(.015f, .019f, .024f);
        FVector2D A = Point(0);
        for (int32 I = 1; I <= Steps; ++I)
        {
            const FVector2D B = Point(float(I) / Steps);
            const bool bCovered = (I - .5f) <= Fraction * Steps;
            const FLinearColor Edge = bCovered ? Orange : Silver;
            const FLinearColor Fill = bCovered ? FLinearColor(.45f, .045f, .005f) : FLinearColor(.17f, .22f, .25f);
            const FVector2D TA(A.X, A.Y - 2), TB(B.X, B.Y - 2);
            const FVector2D BA(A.X, Y), BB(B.X, Y);
            Triangle(A, B, BB, Fill, Fill, Base);
            Triangle(A, BB, BA, Fill, Base, Base);
            Triangle(TA, TB, B, Edge, Edge, Edge);
            Triangle(TA, B, A, Edge, Edge, Edge);
            A = B;
        }
        Canvas.K2_DrawTriangle(nullptr, MoveTemp(Mesh));
        const FVector2D Marker = Point(Fraction) - FVector2D(0, 1);
        Rect(Marker.X - 1, Marker.Y, 2, Y - Marker.Y, Orange);
        Canvas.K2_DrawPolygon(nullptr, Marker * Scale, FVector2D(6, 6) * Scale, 24, Paper);
        Canvas.K2_DrawPolygon(nullptr, Marker * Scale, FVector2D(4, 4) * Scale, 24, Orange);
    }
};

inline void Draw(UCanvas* Canvas, const FRidgeHUDState& Ride, TConstArrayView<float> Elevation)
{
    if (!Canvas || Canvas->SizeX <= 0 || Canvas->SizeY <= 0 || Ride.LapLengthM <= 0) return;
    const float Scale = FMath::Min(Canvas->SizeX / 1280.f, Canvas->SizeY / 720.f);
    const float Width = Canvas->SizeX / Scale, Height = Canvas->SizeY / Scale;
    const FInstruments UI{*Canvas, Scale};
    constexpr float Margin = 22;
    const float Left = Margin, Right = Width - Margin - 312, Top = Margin;
    const FLinearColor Rule(1.f, 1.f, 1.f, .18f);
    const float Kph = Ride.SpeedMPS * 3.6f;
    const int32 Seconds = FMath::FloorToInt(Ride.ElapsedS);
    const float Laps = Ride.DistanceM / Ride.LapLengthM;
    const int32 Completed = FMath::FloorToInt(Laps);
    const float Progress = Laps - Completed;

    UI.Rect(Left, Top, 276, 116, Ink);
    UI.Rect(Left, Top, 4, 116, Orange);
    UI.Rect(Left + 138, Top + 12, 1, 58, Rule);
    UI.Rect(Left + 16, Top + 82, 244, 1, Rule);
    UI.Label(Left + 70, Top + 17, TEXT("WATTS"), 10, Silver);
    UI.Label(Left + 206, Top + 17, TEXT("KM/H"), 10, Silver);
    UI.Label(Left + 70, Top + 50, FString::Printf(TEXT("%.0f"), Ride.Watts),
             Ride.Watts >= 999.5f ? 34 : 39, Paper, TEXT("BlackItalic"));
    UI.Label(Left + 206, Top + 50, FString::Printf(TEXT("%.1f"), Kph),
             Kph >= 99.95f ? 31 : 39, Paper, TEXT("BlackItalic"));
    UI.Label(Left + 70, Top + 98, FString::Printf(TEXT("%.0f RPM"), Ride.RPM), 13, Paper);
    UI.Label(Left + 206, Top + 98, FString::Printf(TEXT("%d:%02d:%02d"),
             Seconds / 3600, (Seconds / 60) % 60, Seconds % 60), 13, Paper);

    UI.Rect(Right, Top, 312, 116, Ink);
    for (int32 I = 0; I < 3; ++I)
    {
        FCanvasTileItem Stripe(FVector2D(Right + 17 + 8*I, Top + 12) * Scale, FVector2D(5, 14) * Scale, Orange);
        Stripe.Rotation = FRotator(0, 24, 0);
        Stripe.PivotPoint = FVector2D(.5, .5);
        Canvas->DrawItem(Stripe);
    }
    UI.Label(Right + 97, Top + 18, TEXT("VAL SERRA"), 15, Paper, TEXT("BlackItalic"));
    const float Grade = Ride.GradePercent;
    UI.Label(Right + 254, Top + 18, FMath::Abs(Grade) < .05f ? FString(TEXT("0.0%")) :
             FString::Printf(TEXT("%+.1f%%"), Grade), 18, Grade > 0 ? FLinearColor(1.f, .35f, .12f) : Paper,
             TEXT("BlackItalic"));
    UI.Profile(Right + 16, Top + 84, Elevation, Progress);
    UI.Label(Right + 40, Top + 99, FString::Printf(TEXT("LAP %02d"), Completed + 1), 10, Paper);
    const float Remaining = (1.f - Progress) * Ride.LapLengthM;
    UI.Label(Right + 134, Top + 99, Remaining >= 1000 ? FString::Printf(TEXT("%.2f KM LEFT"), Remaining / 1000)
             : FString::Printf(TEXT("%.0f M LEFT"), Remaining), 10, Silver);
    UI.Label(Right + 247, Top + 99, FString::Printf(TEXT("%.2f KM"), Ride.DistanceM / 1000), 12, Paper);

    const float Mid = Width / 2;
    if (Ride.bPaused || Ride.bWaiting)
    {
        UI.Rect(Mid - 151, Top, 302, 46, Ink);
        UI.Rect(Mid - 151, Top + 46, 302, 3, Orange);
        UI.Label(Mid, Top + 22, Ride.bPaused ? TEXT("PAUSED") : TEXT("WAITING FOR POWER"),
                 18, Paper, TEXT("BlackItalic"));
    }
    if (Ride.ElapsedS < 15 || Ride.bPaused || Ride.bWaiting)
    {
        // Leave the road clear after the start. Pause brings back the controls.
        const float Y = Height - Margin - 19;
        const float X = Mid - (Ride.bTrainer ? 191 : 306);
        UI.Rect(X, Y - 19, Ride.bTrainer ? 382 : 612, 38, Ink);
        auto Hint = [&](float Start, float KeyWidth, const TCHAR* Key, float ActionWidth, const TCHAR* Action)
        {
            UI.Rect(Start, Y - 10, KeyWidth, 20, Paper);
            UI.Label(Start + KeyWidth / 2, Y, Key, 9, FLinearColor::Black);
            UI.Label(Start + KeyWidth + 6 + ActionWidth / 2, Y, Action, 9, Paper);
        };
        if (!Ride.bTrainer)
        {
            Hint(X + 11, 77, TEXT("UP / DOWN"), 44, TEXT("POWER"));
            Hint(X + 156, 20, TEXT("X"), 40, TEXT("COAST"));
        }
        const float First = X + (Ride.bTrainer ? 11 : 241);
        Hint(First,       20, TEXT("C"),     51, TEXT("CAMERA"));
        Hint(First + 93,  49, TEXT("SPACE"), 50, Ride.bPaused ? TEXT("RESUME") : TEXT("PAUSE"));
        Hint(First + 215, 20, TEXT("H"),     28, TEXT("HUD"));
        Hint(First + 285, 33, TEXT("ESC"),   32, TEXT("EXIT"));
    }
}
}
