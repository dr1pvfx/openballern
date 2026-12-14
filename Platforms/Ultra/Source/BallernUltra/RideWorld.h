#pragma once

#include "CoreMinimal.h"

// Matches RideWorld.ultraID in the Swift host. OBU2 view bits 4 through 7.
enum class ERideWorld : uint8
{
    Route, Azure, Dunes, Fjord, Alpine, Blossom, Canyon, Ember, Midnight, Roam
};
