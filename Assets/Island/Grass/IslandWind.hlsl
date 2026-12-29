#ifndef ISLAND_WIND_INCLUDED
#define ISLAND_WIND_INCLUDED
// One wind for grass and leaves: broad gusts rolling across the island plus a small flutter.
static const float2 WindDir = float2(0.8, 0.6);
float WindHash(float2 p) { return frac(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
float WindNoise(float2 p)
{
    float2 i = floor(p), f = p - i;
    f = f * f * (3 - 2 * f);
    return lerp(lerp(WindHash(i), WindHash(i + float2(1, 0)), f.x), lerp(WindHash(i + float2(0, 1)), WindHash(i + 1), f.x), f.y);
}
// 0..1
float Gust(float2 xz, float time)
{
    float n = WindNoise(xz * 0.06 - WindDir * time * 0.45) * 0.7 + WindNoise(xz * 0.21 - WindDir * time * 0.9) * 0.3;
    return smoothstep(0.25, 0.8, n);
}
#endif
