Shader "Island/Foliage"
{
    Properties
    {
        [MainTexture] _BaseMap ("Leaves (alpha = shape)", 2D) = "white" {}
        [MainColor] _BaseColor ("Tint", Color) = (1,1,1,1)
        _Cutoff ("Alpha Cutoff", Range(0,1)) = 0.4
        _ShadowTint ("Shadow Tint", Color) = (0.62,0.68,0.82,1)
        _Through ("Light Through Leaves", Range(0,2)) = 0.8
        _Sway ("Wind Sway (metres)", Range(0,1)) = 0.35
        [Enum(UnityEngine.Rendering.CullMode)] _Cull ("Cull", Float) = 0
    }
    SubShader
    {
        Tags { "RenderType"="TransparentCutout" "RenderPipeline"="UniversalPipeline" "Queue"="AlphaTest" }
        Cull [_Cull]
        HLSLINCLUDE
        #pragma multi_compile_instancing
        #pragma multi_compile_fragment _ LOD_FADE_CROSSFADE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"
        #if defined(LOD_FADE_CROSSFADE)
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/LODCrossFade.hlsl"
        #endif
        #include "Grass/IslandWind.hlsl"
        CBUFFER_START(UnityPerMaterial)
            float4 _BaseMap_ST;
            half4 _BaseColor, _ShadowTint;
            float _Cutoff, _Through, _Sway, _Cull;
        CBUFFER_END
        float _WindTime;
        TEXTURE2D(_BaseMap); SAMPLER(sampler_BaseMap);
        // vertex colour: r = occlusion inside the canopy, g = sway weight, b = phase
        struct A { float4 pos : POSITION; float3 n : NORMAL; float2 uv : TEXCOORD0; half4 col : COLOR; UNITY_VERTEX_INPUT_INSTANCE_ID };
        struct V { float4 pos : SV_POSITION; float3 ws : TEXCOORD0; float3 n : TEXCOORD1; float3 uvFog : TEXCOORD2; half occ : TEXCOORD3; };
        V Vert(A i)
        {
            UNITY_SETUP_INSTANCE_ID(i);
            V o;
            o.ws = TransformObjectToWorld(i.pos.xyz);
            float gust = Gust(o.ws.xz, _WindTime), a = _WindTime * 3 + i.col.b * 20;
            o.ws.xz += (WindDir * (gust * 0.8 + 0.1) + float2(sin(a), cos(a * 1.3)) * (0.06 + 0.12 * gust)) * i.col.g * _Sway;
            o.ws.y += sin(a * 1.1) * i.col.g * _Sway * 0.1;
            o.pos = TransformWorldToHClip(o.ws);
            o.n = TransformObjectToWorldNormal(i.n);
            o.uvFog = float3(TRANSFORM_TEX(i.uv, _BaseMap), ComputeFogFactor(o.pos.z));
            o.occ = i.col.r;
            return o;
        }
        half4 Sample(V i)
        {
            half4 c = SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, i.uvFog.xy);
            clip(c.a - _Cutoff);
            #if defined(LOD_FADE_CROSSFADE)
            LODFadeCrossFade(i.pos);
            #endif
            return c;
        }
        ENDHLSL
        Pass
        {
            Tags { "LightMode"="UniversalForward" }
            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment Frag
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE
            #pragma multi_compile_fragment _ _SHADOWS_SOFT _SHADOWS_SOFT_LOW _SHADOWS_SOFT_MEDIUM _SHADOWS_SOFT_HIGH
            #pragma multi_compile_fog
            half4 Frag(V i) : SV_Target
            {
                half3 c = Sample(i).rgb * _BaseColor.rgb;
                Light l = GetMainLight(TransformWorldToShadowCoord(i.ws));
                half3 sun = l.color / max(1, Max3(l.color.r, l.color.g, l.color.b));
                half3 n = normalize(i.n), v = GetWorldSpaceNormalizeViewDir(i.ws);
                half lit = smoothstep(-0.25, 0.65, dot(n, l.direction)) * lerp(0.25, 1, l.shadowAttenuation);
                half through = pow(saturate(dot(-v, l.direction)), 3) * l.shadowAttenuation * _Through;
                half3 o = c * sun * lerp(_ShadowTint.rgb, 1.7, lit) * lerp(0.5, 1, i.occ) + c * half3(1, 1, 0.45) * sun * through;
                return half4(MixFog(o, i.uvFog.z), 1);
            }
            ENDHLSL
        }
        Pass
        {
            Tags { "LightMode"="ShadowCaster" }
            ColorMask 0
            HLSLPROGRAM
            #pragma vertex ShadowVert
            #pragma fragment Frag
            #pragma multi_compile_vertex _ _CASTING_PUNCTUAL_LIGHT_SHADOW
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl"
            float3 _LightDirection, _LightPosition;
            V ShadowVert(A i)
            {
                V o = Vert(i);
                #if _CASTING_PUNCTUAL_LIGHT_SHADOW
                float3 d = normalize(_LightPosition - o.ws);
                #else
                float3 d = _LightDirection;
                #endif
                o.pos = ApplyShadowClamping(TransformWorldToHClip(ApplyShadowBias(o.ws, d, d)));   // cards: push along the light, not the fake normal
                return o;
            }
            half4 Frag(V i) : SV_Target { Sample(i); return 0; }
            ENDHLSL
        }
        Pass
        {
            Tags { "LightMode"="DepthOnly" }
            ColorMask R
            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment Frag
            half Frag(V i) : SV_Target { Sample(i); return i.pos.z; }
            ENDHLSL
        }
        Pass
        {
            Tags { "LightMode"="DepthNormals" }
            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment Frag
            half4 Frag(V i) : SV_Target { Sample(i); return half4(NormalizeNormalPerPixel(i.n), 0); }
            ENDHLSL
        }
    }
}
