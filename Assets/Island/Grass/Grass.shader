Shader "Island/Grass"
{
    Properties
    {
        _Tip ("Tip Color", Color) = (0.62,0.78,0.24,1)
        _TipDry ("Tip Color (dry clumps)", Color) = (0.80,0.80,0.36,1)
        _RootDark ("Root Darkness", Range(0,1)) = 0.45
        _ShadowTint ("Shadow Tint", Color) = (0.55,0.58,0.78,1)
        _WindBend ("Wind Bend", Range(0,2)) = 0.9
    }
    SubShader
    {
        Tags { "RenderType"="Opaque" "RenderPipeline"="UniversalPipeline" "Queue"="Geometry+10" }
        Pass
        {
            Tags { "LightMode"="UniversalForward" }
            Cull Off
            HLSLPROGRAM
            #pragma target 4.5
            #pragma vertex Vert
            #pragma fragment Frag
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE
            #pragma multi_compile_fog
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"
            #define UNITY_INDIRECT_DRAW_ARGS IndirectDrawIndexedArgs
            #include "UnityIndirect.cginc"
            struct Blade { float3 pos; uint heightWidth, facingBend, tintGust; };
            StructuredBuffer<Blade> _Blades;
            TEXTURE2D(_GroundMap); SAMPLER(sampler_GroundMap);
            float4 _Area;
            float _WindTime;
            half4 _Tip, _TipDry, _ShadowTint;
            float _RootDark, _WindBend;

            struct V { float4 pos : SV_POSITION; float3 ws : TEXCOORD0; half3 col : COLOR; float fog : TEXCOORD1; };

            V Vert(float3 v : POSITION, uint svid : SV_InstanceID)   // v.x = side (-1..1), v.y = 0 root .. 1 tip
            {
                InitIndirectDrawArgs(0);
                Blade b = _Blades[GetIndirectInstanceID(svid)];
                float height = f16tof32(b.heightWidth), width = f16tof32(b.heightWidth >> 16);
                float facing = f16tof32(b.facingBend), bend = f16tof32(b.facingBend >> 16);
                float tint = f16tof32(b.tintGust), gust = f16tof32(b.tintGust >> 16);

                float t = v.y;
                float2 dir; sincos(facing, dir.y, dir.x);
                float flutter = sin(_WindTime * (2.5 + tint * 2) + facing * 3 + dot(b.pos.xz, 0.7)) * (0.04 + 0.1 * gust);
                // quadratic bezier: straight up, then over in the lean + wind direction; the tip drops to keep the length
                float2 over = dir * (bend + flutter) + float2(0.8, 0.6) * gust * _WindBend;
                float reach = length(over); over *= 1 / sqrt(1 + reach * reach);
                float drop = sqrt(saturate(1 - dot(over, over)));
                float3 p1 = float3(over.x * 0.15, 0.6, over.y * 0.15), p2 = float3(over.x, max(0.25, drop), over.y);
                float3 c = (2 * (1 - t) * t * p1 + t * t * p2) * height;
                float3 tangent = normalize(2 * (1 - t) * p1 + 2 * t * (p2 - p1));

                float3 side = float3(-dir.y, 0, dir.x), ws = b.pos + c;
                float3 view = normalize(_WorldSpaceCameraPos - ws), n = normalize(cross(side, tangent));
                // blades seen edge-on would vanish into sub-pixel slivers: turn them slightly toward the camera
                float edge = 1 - abs(dot(n, view));
                side = normalize(lerp(side, normalize(cross(tangent, view)) * (dot(cross(tangent, view), side) < 0 ? -1 : 1), edge * edge * 0.7));
                ws += side * v.x * width * 0.5 * (1 - t * t);

                Light sun = GetMainLight();
                half3 ground = SAMPLE_TEXTURE2D_LOD(_GroundMap, sampler_GroundMap, (b.pos.xz - _Area.xy) / _Area.zw, 0).rgb;
                half3 tip = lerp(_Tip.rgb, _TipDry.rgb, smoothstep(0.55, 0.95, tint)) * lerp(0.75, 1.1, tint);
                half3 root = ground * (1 - _RootDark);
                half3 col = lerp(root, lerp(ground * 1.15, tip, 0.6), smoothstep(0, 0.9, t));
                if (dot(n, view) < 0) n = -n;
                half glow = pow(saturate(dot(-view, sun.direction)), 3) * t;                       // sun through the blade
                half sheen = pow(saturate(dot(normalize(view + sun.direction), n)), 12) * t * (0.35 + gust);  // silver wave in the gusts
                col = col * (0.85 + 0.15 * saturate(dot(n, sun.direction)) + 0.6 * glow) + sheen * 0.14;

                V o;
                o.ws = ws; o.pos = TransformWorldToHClip(ws); o.col = col; o.fog = ComputeFogFactor(o.pos.z);
                return o;
            }
            half4 Frag(V i) : SV_Target
            {
                Light l = GetMainLight(TransformWorldToShadowCoord(i.ws));
                half3 sun = l.color / max(1, Max3(l.color.r, l.color.g, l.color.b));
                return half4(MixFog(i.col * sun * lerp(_ShadowTint.rgb, 1, l.shadowAttenuation), i.fog), 1);
            }
            ENDHLSL
        }
    }
}
