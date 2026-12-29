Shader "Island/Cel Outline"
{
    Properties
    {
        [MainColor] _BaseColor ("Color (times vertex colour)", Color) = (1,1,1,1)
        [MainTexture] _BaseMap ("Texture", 2D) = "white" {}
        _ShadowTint ("Shadow Tint", Color) = (0.62,0.55,0.80,1)
        _InkColor ("Ink Color", Color) = (0.115,0.095,0.22,1)
        _InkPixels ("Ink Width (pixels at 1080p)", Range(0,8)) = 3.5
        _InkMax ("Ink Max Width (metres)", Range(0,0.1)) = 0.03
        _InkPush ("Ink Push Back (metres, for leaves)", Range(0,0.3)) = 0
        [Enum(UnityEngine.Rendering.CullMode)] _Cull ("Cull", Float) = 2
        [Enum(UnityEngine.Rendering.CullMode)] _InkCull ("Ink Cull", Float) = 1
    }
    SubShader
    {
        Tags { "RenderType"="Opaque" "RenderPipeline"="UniversalPipeline" "Queue"="Geometry" }

        HLSLINCLUDE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"
        CBUFFER_START(UnityPerMaterial)
            half4 _BaseColor, _ShadowTint, _InkColor;
            float4 _BaseMap_ST;
            float _InkPixels, _InkMax, _InkPush, _Cull, _InkCull;
        CBUFFER_END
        TEXTURE2D(_BaseMap); SAMPLER(sampler_BaseMap);
        struct A { float4 pos : POSITION; float3 n : NORMAL; float4 smooth : TANGENT; float2 uv : TEXCOORD0; half4 col : COLOR; UNITY_VERTEX_INPUT_INSTANCE_ID };
        struct V { float4 pos : SV_POSITION; float3 ws : TEXCOORD0; float3 n : TEXCOORD1; float fog : TEXCOORD2; float2 uv : TEXCOORD3; half3 col : COLOR; UNITY_VERTEX_OUTPUT_STEREO };
        V Make(A i, float3 ws)
        {
            V o = (V)0;
            UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(o);
            o.ws = ws;
            o.pos = TransformWorldToHClip(ws);
            o.n = TransformObjectToWorldNormal(i.n);
            o.fog = ComputeFogFactor(o.pos.z);
            o.uv = TRANSFORM_TEX(i.uv, _BaseMap);
            o.col = i.col.rgb;
            return o;
        }
        V Vert(A i) { UNITY_SETUP_INSTANCE_ID(i); return Make(i, TransformObjectToWorld(i.pos.xyz)); }
        ENDHLSL

        Pass
        {
            Name "Cel"
            Tags { "LightMode"="UniversalForward" }
            Cull [_Cull]
            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment Frag
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
            #pragma multi_compile_fragment _ _SHADOWS_SOFT _SHADOWS_SOFT_LOW _SHADOWS_SOFT_MEDIUM _SHADOWS_SOFT_HIGH
            #pragma multi_compile_fog
            #pragma multi_compile_instancing
            half4 Frag(V i, bool front : SV_IsFrontFace) : SV_Target
            {
                if (!front) i.n = -i.n;
                #if defined(_MAIN_LIGHT_SHADOWS_SCREEN)
                    float4 sc = ComputeScreenPos(TransformWorldToHClip(i.ws));
                #else
                    float4 sc = TransformWorldToShadowCoord(i.ws);
                #endif
                Light l = GetMainLight(sc);
                half lit = smoothstep(0.02, 0.05, dot(normalize(i.n), l.direction)) * smoothstep(0.45, 0.55, l.shadowAttenuation);
                // strong lights would wash the flat colours out, so cap at 1
                half3 sun = l.color / max(1, Max3(l.color.r, l.color.g, l.color.b));
                half3 c = _BaseColor.rgb * i.col * SAMPLE_TEXTURE2D(_BaseMap, sampler_BaseMap, i.uv).rgb * sun * lerp(_ShadowTint.rgb, 1, lit);
                return half4(MixFog(c, i.fog), 1);
            }
            ENDHLSL
        }

        Pass // back faces pushed outwards; URP draws SRPDefaultUnlit without a renderer feature
        {
            Name "Ink"
            Tags { "LightMode"="SRPDefaultUnlit" }
            Cull [_InkCull]
            HLSLPROGRAM
            #pragma vertex InkVert
            #pragma fragment InkFrag
            #pragma multi_compile_fog
            #pragma multi_compile_instancing
            V InkVert(A i)
            {
                UNITY_SETUP_INSTANCE_ID(i);
                float3 ws = TransformObjectToWorld(i.pos.xyz);
                float w = TransformWorldToHClip(ws).w;
                float width = min(_InkMax, _InkPixels * 2 * w / (abs(UNITY_MATRIX_P._m11) * 1080));
                // leaves are open sheets: their ink is drawn double-sided, slid away from the camera behind the leaf
                return Make(i, ws + TransformObjectToWorldDir(i.smooth.xyz) * width - UNITY_MATRIX_V[2].xyz * _InkPush);
            }
            half4 InkFrag(V i) : SV_Target { return half4(MixFog(_InkColor.rgb, i.fog), 1); }
            ENDHLSL
        }

        Pass
        {
            Name "ShadowCaster"
            Tags { "LightMode"="ShadowCaster" }
            Cull [_Cull]
            ColorMask 0
            HLSLPROGRAM
            #pragma vertex ShadowVert
            #pragma fragment Frag
            #pragma multi_compile_instancing
            #pragma multi_compile_vertex _ _CASTING_PUNCTUAL_LIGHT_SHADOW
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl"
            float3 _LightDirection, _LightPosition;
            V ShadowVert(A i)
            {
                UNITY_SETUP_INSTANCE_ID(i);
                V o = Make(i, TransformObjectToWorld(i.pos.xyz));
                #if _CASTING_PUNCTUAL_LIGHT_SHADOW
                    float3 dir = normalize(_LightPosition - o.ws);
                #else
                    float3 dir = _LightDirection;
                #endif
                o.pos = ApplyShadowClamping(TransformWorldToHClip(ApplyShadowBias(o.ws, o.n, dir)));
                return o;
            }
            half4 Frag(V i) : SV_Target { return 0; }
            ENDHLSL
        }

        Pass
        {
            Name "DepthOnly"
            Tags { "LightMode"="DepthOnly" }
            Cull [_Cull]
            ColorMask R
            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment Frag
            #pragma multi_compile_instancing
            half Frag(V i) : SV_Target { return i.pos.z; }
            ENDHLSL
        }

        Pass // needed by the renderer's SSAO prepass
        {
            Name "DepthNormals"
            Tags { "LightMode"="DepthNormals" }
            Cull [_Cull]
            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment Frag
            #pragma multi_compile_instancing
            half4 Frag(V i) : SV_Target { return half4(NormalizeNormalPerPixel(i.n), 0); }
            ENDHLSL
        }
    }
}
