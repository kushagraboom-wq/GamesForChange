using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

// Dense grass with no GameObjects and no per-blade CPU work: a compute shader scatters blades in four rings around
// each camera, throws away what it can't see, and the survivors are drawn with four indirect calls.
[ExecuteAlways]
public class IslandGrass : MonoBehaviour
{
    public ComputeShader cull;
    public Material material;
    public Texture2D heightMap, groundMap;
    public Rect area = new Rect(-150, -150, 300, 300);
    [Range(0.04f, 0.3f), Tooltip("Metres between blades next to the camera. Lower is denser and slower.")] public float spacing = 0.065f;
    [Range(40, 300)] public float distance = 180;
    [Range(0.1f, 1.5f)] public float height = 0.75f;
    [Range(0.01f, 0.1f)] public float width = 0.028f;

    static readonly float[] Rings = { 0.08f, 0.2f, 0.45f, 1 };   // ring edges as a share of distance
    static readonly int[] Segments = { 6, 3, 2, 1 };
    const int Stride = 24;

    readonly GraphicsBuffer[] blades = new GraphicsBuffer[4], args = new GraphicsBuffer[4];
    readonly Mesh[] meshes = new Mesh[4];
    readonly MaterialPropertyBlock[] props = new MaterialPropertyBlock[4];
    readonly Plane[] planes = new Plane[6];
    readonly Vector4[] planeVectors = new Vector4[6];
    readonly Vector3[] corners = new Vector3[4];
    float builtSpacing, builtDistance;

    void OnEnable() => RenderPipelineManager.beginCameraRendering += Draw;
    void OnDisable() { RenderPipelineManager.beginCameraRendering -= Draw; Release(); }

    void Release()
    {
        for (int i = 0; i < 4; i++)
        {
            blades[i]?.Release(); args[i]?.Release(); blades[i] = args[i] = null;
            if (meshes[i]) DestroyImmediate(meshes[i]);
        }
    }

    float Edge(int i) => i < 0 ? 0 : Rings[i] * distance;
    float Cell(int i) => spacing * (1 << i);

    void Build()
    {
        Release();
        builtSpacing = spacing; builtDistance = distance;
        for (int i = 0; i < 4; i++)
        {
            float outer = Edge(i) / Cell(i) + 2, inner = Mathf.Max(0, Edge(i - 1) / Cell(i) - 2);
            int max = Mathf.CeilToInt(Mathf.PI * (outer * outer - inner * inner));   // every blade in the ring: can't overflow
            blades[i] = new GraphicsBuffer(GraphicsBuffer.Target.Append, max, Stride);
            args[i] = new GraphicsBuffer(GraphicsBuffer.Target.IndirectArguments, 1, GraphicsBuffer.IndirectDrawIndexedArgs.size);
            meshes[i] = BladeMesh(Segments[i]);
            args[i].SetData(new[] { new GraphicsBuffer.IndirectDrawIndexedArgs { indexCountPerInstance = meshes[i].GetIndexCount(0) } });
            props[i] = new MaterialPropertyBlock();
        }
    }

    static Mesh BladeMesh(int segments)
    {
        var v = new List<Vector3>(); var t = new List<int>();
        for (int s = 0; s < segments; s++)
        {
            float y = s / (float)segments;
            v.Add(new Vector3(-1, y)); v.Add(new Vector3(1, y));
            int a = s * 2;
            t.AddRange(s == segments - 1 ? new[] { a, a + 2, a + 1 } : new[] { a, a + 2, a + 1, a + 1, a + 2, a + 3 });
        }
        v.Add(new Vector3(0, 1));
        var m = new Mesh { hideFlags = HideFlags.HideAndDontSave };
        m.SetVertices(v); m.SetTriangles(t, 0);
        return m;
    }

    void Draw(ScriptableRenderContext context, Camera cam)
    {
        if (!cull || !material || !heightMap || !groundMap || !SystemInfo.supportsComputeShaders) return;
        if (cam.cameraType == CameraType.Preview || cam.cameraType == CameraType.Reflection || (cam.cullingMask & (1 << gameObject.layer)) == 0) return;
        if (blades[0] == null || builtSpacing != spacing || builtDistance != distance) Build();

        GeometryUtility.CalculateFrustumPlanes(cam, planes);
        for (int i = 0; i < 6; i++) planeVectors[i] = new Vector4(planes[i].normal.x, planes[i].normal.y, planes[i].normal.z, planes[i].distance);
        Vector3 eye = cam.transform.position;
        float time = Application.isPlaying ? Time.time : Time.realtimeSinceStartup;
        var box = new Vector4(area.xMin, area.yMin, area.width, area.height);
        cull.SetVectorArray("_Planes", planeVectors);
        cull.SetVector("_Area", box);
        cull.SetVector("_Eye", eye);
        cull.SetInt("_Last", 3);
        cull.SetFloat("_Spacing", spacing);
        cull.SetFloat("_Height", height);
        cull.SetFloat("_Width", width);
        cull.SetFloat("_WindTime", time);
        cull.SetTexture(0, "_HeightMap", heightMap);
        cull.SetTexture(0, "_GroundMap", groundMap);
        Shader.SetGlobalFloat("_WindTime", time);   // leaves sway to the same clock

        for (int i = 0; i < 4; i++)
        {
            float cell = Cell(i), outer = Edge(i);
            // only visit cells under the visible part of the ring, inside the island
            Rect r = Rect.MinMaxRect(Mathf.Max(area.xMin, eye.x - outer), Mathf.Max(area.yMin, eye.z - outer), Mathf.Min(area.xMax, eye.x + outer), Mathf.Min(area.yMax, eye.z + outer));
            if (!cam.orthographic) r = Overlap(r, Footprint(cam, outer));
            if (r.width <= 0 || r.height <= 0) continue;
            int x0 = Mathf.FloorToInt(r.xMin / cell), z0 = Mathf.FloorToInt(r.yMin / cell);
            int nx = Mathf.CeilToInt(r.xMax / cell) - x0, nz = Mathf.CeilToInt(r.yMax / cell) - z0;

            blades[i].SetCounterValue(0);
            cull.SetBuffer(0, "_Blades", blades[i]);
            cull.SetInt("_Level", i);
            cull.SetInts("_Origin", x0, z0);
            cull.SetInts("_Count", nx, nz);
            cull.SetVector("_Ring", new Vector2(Edge(i - 1), outer));
            cull.Dispatch(0, (nx + 7) / 8, (nz + 7) / 8, 1);
            GraphicsBuffer.CopyCount(blades[i], args[i], 4);   // instanceCount

            props[i].SetBuffer("_Blades", blades[i]);
            props[i].SetTexture("_GroundMap", groundMap);
            props[i].SetVector("_Area", box);
            var rp = new RenderParams(material) { camera = cam, layer = gameObject.layer, matProps = props[i], shadowCastingMode = ShadowCastingMode.Off, receiveShadows = true, worldBounds = new Bounds(eye, Vector3.one * outer * 2.2f) };
            Graphics.RenderMeshIndirect(rp, meshes[i], args[i]);
        }
    }

    // ground rectangle covered by the view frustum out to a distance
    Rect Footprint(Camera cam, float far)
    {
        Vector3 e = cam.transform.position; var r = new Rect(e.x, e.z, 0, 0);
        cam.CalculateFrustumCorners(new Rect(0, 0, 1, 1), 1, Camera.MonoOrStereoscopicEye.Mono, corners);
        foreach (var c in corners)
        {
            Vector3 p = e + cam.transform.TransformVector(c) * far;
            r = Rect.MinMaxRect(Mathf.Min(r.xMin, p.x), Mathf.Min(r.yMin, p.z), Mathf.Max(r.xMax, p.x), Mathf.Max(r.yMax, p.z));
        }
        return Rect.MinMaxRect(r.xMin - 2, r.yMin - 2, r.xMax + 2, r.yMax + 2);
    }
    static Rect Overlap(Rect a, Rect b) => Rect.MinMaxRect(Mathf.Max(a.xMin, b.xMin), Mathf.Max(a.yMin, b.yMin), Mathf.Min(a.xMax, b.xMax), Mathf.Min(a.yMax, b.yMax));

    // blades drawn last frame per ring; stalls the GPU, for profiling only
    public int[] CountBlades()
    {
        var n = new int[4]; var d = new GraphicsBuffer.IndirectDrawIndexedArgs[1];
        for (int i = 0; i < 4; i++) if (args[i] != null) { args[i].GetData(d); n[i] = (int)d[0].instanceCount; }
        return n;
    }
}
