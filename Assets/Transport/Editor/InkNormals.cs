using System.Collections.Generic;
using System.Linq;
using UnityEditor;
using UnityEngine;

// Hard edges split a mesh's normals, which would tear the outline at every corner.
// Store one averaged normal per position in the tangents; "Island/Cel Outline" pushes along it.
class InkNormals : AssetPostprocessor
{
    public override uint GetVersion() => 3;  // bump when the stored normals change, so models reimport

    void OnPostprocessModel(GameObject root)
    {
        if (!assetPath.StartsWith("Assets/Transport/") && !assetPath.StartsWith("Assets/Island/")) return;
        if (root.TryGetComponent<LODGroup>(out var group))   // leafy trees and bushes: no ink, just their LOD distances
        {
            var lods = group.GetLODs();
            float[] at = { 0.25f, 0.09f, 0.012f };
            for (int i = 0; i < lods.Length; i++) { lods[i].screenRelativeTransitionHeight = at[i]; lods[i].fadeTransitionWidth = 0.2f; }
            group.fadeMode = LODFadeMode.CrossFade;
            group.SetLODs(lods);
            return;
        }
        // Blender's exporter misplaces nested meshes, so the propeller arrives beside the motor
        var propeller = root.transform.Find("Skiff_Propeller");
        if (propeller) propeller.SetParent(root.transform.Find("Skiff_Motor"), true);
        foreach (var filter in root.GetComponentsInChildren<MeshFilter>())
        {
            var mesh = filter.sharedMesh;
            Vector3[] pos = mesh.vertices, nor = mesh.normals;
            var faces = new Dictionary<Vector3, List<Vector3>>();
            for (int i = 0; i < pos.Length; i++)
            {
                if (!faces.TryGetValue(pos[i], out var list)) faces[pos[i]] = list = new List<Vector3>();
                if (!list.Any(n => Vector3.Dot(n, nor[i]) > 0.999f)) list.Add(nor[i]);
            }
            var rim = assetPath.Contains("/Veg_") ? Rim(pos, mesh.triangles) : new Dictionary<Vector3, Vector3>();
            mesh.tangents = pos.Select(p =>
            {
                if (rim.TryGetValue(p, out var r) && r.sqrMagnitude > 1e-6f) { r.Normalize(); return new Vector4(r.x, r.y, r.z, 1); }
                var n = faces[p].Aggregate(Vector3.zero, (a, b) => a + b).normalized;
                return new Vector4(n.x, n.y, n.z, 1);
            }).ToArray();
        }
    }

    // Leaves are open sheets, so their outline has to grow sideways, away from the free edges.
    static Dictionary<Vector3, Vector3> Rim(Vector3[] pos, int[] tris)
    {
        var edges = new Dictionary<(Vector3, Vector3), (int count, Vector3 outward)>();
        for (int t = 0; t < tris.Length; t++)
        {
            int k = t / 3 * 3;
            Vector3 a = pos[tris[t]], b = pos[tris[k + (t - k + 1) % 3]], c = pos[tris[k + (t - k + 2) % 3]];
            var key = edges.ContainsKey((b, a)) ? (b, a) : (a, b);
            edges.TryGetValue(key, out var e);
            edges[key] = (e.count + 1, Vector3.ProjectOnPlane(a - c, b - a).normalized);
        }
        var rim = new Dictionary<Vector3, Vector3>();
        foreach (var e in edges.Where(e => e.Value.count == 1))
            foreach (var p in new[] { e.Key.Item1, e.Key.Item2 })
            {
                rim.TryGetValue(p, out var sum);
                rim[p] = sum + e.Value.outward;
            }
        return rim;
    }
}
