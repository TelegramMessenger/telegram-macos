from pathlib import Path
import struct
import subprocess
import tempfile
import zlib
import numpy as np

ROOT = Path(__file__).resolve().parent
OUTPUT = ROOT / 'exports' / 'Gramy-v2.usdz'


def distance(points):
    x, y, z = np.moveaxis(points, -1, 0)
    px, py = y, -x
    vertices = [(-.28, .26), (.34, 0), (-.28, -.26), (-.18, 0)]
    squared = np.full_like(x, 100)
    inside = np.zeros(x.shape, dtype=bool)
    for a, b in zip(vertices, vertices[-1:] + vertices[:-1]):
        ex, ey = b[0] - a[0], b[1] - a[1]
        ox, oy = px - a[0], py - a[1]
        t = np.clip((ox * ex + oy * ey) / (ex * ex + ey * ey), 0, 1)
        squared = np.minimum(squared, (ox - ex * t)**2 + (oy - ey * t)**2)
        if ey != 0:
            inside ^= ((a[1] > py) != (b[1] > py)) & (px < ex * (py - a[1]) / ey + a[0])
    outline = np.sqrt(squared) * np.where(inside, -1, 1)
    dome = .035 * np.exp(-(x*x + y*y) * 10)
    fold = .012 * np.exp(-x*x*100)
    depth = np.abs(z - dome - fold) - .035
    return np.minimum(np.maximum(outline, depth), 0) + np.hypot(np.maximum(outline, 0), np.maximum(depth, 0)) - .018


def normals(points):
    step = .0001
    gradients = np.stack([distance(points + axis * step) - distance(points - axis * step) for axis in np.eye(3)], axis=-1)
    return gradients / np.linalg.norm(gradients, axis=-1, keepdims=True)


def mesh():
    axes = [np.linspace(-.31, .31, 85), np.linspace(-.33, .39, 99), np.linspace(-.065, .12, 29)]
    grid = np.stack(np.meshgrid(*axes, indexing='ij'), axis=-1)
    field = distance(grid)
    offsets = np.array([(0,0,0), (1,0,0), (1,1,0), (0,1,0), (0,0,1), (1,0,1), (1,1,1), (0,1,1)])
    slices = [tuple(slice(o, o + size - 1) for o, size in zip(offset, field.shape)) for offset in offsets]
    values = np.stack([field[s] for s in slices], axis=-1)
    active = (values.min(axis=-1) < 0) & (values.max(axis=-1) > 0)
    positions = np.stack([grid[s][active] for s in slices], axis=1)
    values = values[active]
    triangles = []
    tetrahedra = [(0,1,2,6), (0,2,3,6), (0,3,7,6), (0,7,4,6), (0,4,5,6), (0,5,1,6)]
    for tetrahedron in tetrahedra:
        p, d = positions[:, tetrahedron], values[:, tetrahedron]
        codes = ((d < 0) * np.array([1,2,4,8])).sum(axis=1)
        for code in range(1, 15):
            selected = codes == code
            if not selected.any():
                continue
            points, distances = p[selected], d[selected]
            inner = [i for i in range(4) if code & (1 << i)]
            outer = [i for i in range(4) if not code & (1 << i)]
            def edge(a, b):
                t = distances[:, a] / (distances[:, a] - distances[:, b])
                return points[:, a] + t[:, None] * (points[:, b] - points[:, a])
            if len(inner) == 1:
                triangles.append(np.stack([edge(inner[0], b) for b in outer], axis=1))
            elif len(outer) == 1:
                triangles.append(np.stack([edge(a, outer[0]) for a in inner], axis=1))
            else:
                a, b = inner
                c, e = outer
                ac, ad, bc, bd = edge(a,c), edge(a,e), edge(b,c), edge(b,e)
                triangles.extend([np.stack([ac,ad,bc], axis=1), np.stack([ad,bd,bc], axis=1)])
    triangles = np.concatenate(triangles)
    winding = np.cross(triangles[:,1]-triangles[:,0], triangles[:,2]-triangles[:,0])
    flip = (winding * normals(triangles.mean(axis=1))).sum(axis=1) < 0
    triangles[flip] = triangles[flip][:, [0,2,1]]
    vertices, inverse = np.unique(triangles.reshape(-1,3).astype(np.float32), axis=0, return_inverse=True)
    faces = inverse.reshape(-1,3)
    valid = (faces[:,0] != faces[:,1]) & (faces[:,1] != faces[:,2]) & (faces[:,0] != faces[:,2])
    faces = faces[valid]
    edges = np.sort(np.concatenate([faces[:,[0,1]], faces[:,[1,2]], faces[:,[2,0]]]), axis=1)
    _, counts = np.unique(edges, axis=0, return_counts=True)
    assert np.all(counts == 2), 'Mesh must be closed and manifold'
    assert len(vertices) - len(counts) + len(faces) == 2, 'Mesh must have a single closed surface'
    return vertices, faces, normals(vertices.astype(np.float64))


def smooth(a, b, value):
    t = np.clip((value-a)/(b-a), 0, 1)
    return t*t*(3-2*t)


def capsule(x, y, a, b, radius):
    ex, ey = b[0]-a[0], b[1]-a[1]
    t = np.clip(((x-a[0])*ex+(y-a[1])*ey)/(ex*ex+ey*ey), 0, 1)
    return np.hypot(x-a[0]-t*ex, y-a[1]-t*ey)-radius


def texture(path):
    size = 1024
    x, y = np.meshgrid(-.32+(np.arange(size)+.5)/size*.64, .39-(np.arange(size)+.5)/size*.72)
    boundary = .018*np.sin(y*13)
    blend = smooth(boundary-.002,boundary+.002,x)[...,None]
    base = np.array([.62,.84,.95])*(1-blend)+np.array([.965,.98,.99])*blend
    noise = np.random.default_rng(12).uniform(-.5,.5,x.shape)[...,None]*.3*.055
    depth_center=.035*np.exp(-(x*x+y*y)*10)+.012*np.exp(-x*x*100)
    inset=-distance(np.stack([x,y,depth_center],axis=-1))-.018
    base += noise*smooth(.025,.065,inset)[...,None]
    eye = np.ones_like(x)
    glint = np.ones_like(x)
    for side in [-1,1]:
        cx, cy = side*.072, -.045
        eye = np.minimum(eye, capsule(x,y,(cx,cy-.013),(cx,cy+.013),.010))
        glint = np.minimum(glint,np.hypot(x-cx+.003,y-cy-.010)-.0025)
    mouth = np.ones_like(x)
    for j in range(20):
        a,b = j/20,(j+1)/20
        p0 = (-.066+.132*a,-.121-.027*np.sin(a*np.pi))
        p1 = (-.066+.132*b,-.121-.027*np.sin(b*np.pi))
        mouth = np.minimum(mouth,capsule(x,y,p0,p1,.0032))
    aa=.0006
    ink=(1-smooth(-aa,aa,np.minimum(eye,mouth)))[...,None]
    front=base*(1-ink)+np.array([.11,.18,.23])*ink
    shine=(1-smooth(-aa,aa,glint))[...,None]
    front=front*(1-shine)+np.array([.42,.54,.61])*shine
    rgb=np.uint8(np.clip(np.concatenate([front,base],axis=1)*255,0,255))
    def chunk(kind,data):
        return struct.pack('>I',len(data))+kind+data+struct.pack('>I',zlib.crc32(kind+data)&0xffffffff)
    data=b''.join(b'\x00'+row.tobytes() for row in rgb)
    path.write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',size*2,size,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(data))+chunk(b'IEND',b''))


def tuples(values):
    return ', '.join('('+', '.join(f'{v:.9g}' for v in row)+')' for row in values)


def export(directory):
    vertices, faces, vertex_normals = mesh()
    front = vertex_normals[faces].mean(axis=1)[:,2] >= 0
    seam_keys=np.stack([faces.ravel(),np.repeat(front,3).astype(int)],axis=1)
    unique_keys,remapped=np.unique(seam_keys,axis=0,return_inverse=True)
    split_vertices=vertices[unique_keys[:,0]]
    vertex_normals=vertex_normals[unique_keys[:,0]]
    vertex_uv=(split_vertices[:,:2]-np.array([-.32,-.33]))/np.array([.64,.72])
    vertex_uv[:,0]=vertex_uv[:,0]*.5+np.where(unique_keys[:,1],0,.5)
    faces=remapped.reshape(-1,3)
    assert np.isfinite(vertex_normals).all()
    assert np.all((vertex_uv>=0)&(vertex_uv<=1))
    points=(split_vertices-np.array([0,vertices[:,1].min(),0]))*.27
    texture(directory/'GramyColor.png')
    stage = '''#usda 1.0
(
    defaultPrim = "Gramy"
    metersPerUnit = 1
    upAxis = "Y"
)
def Xform "Gramy" (
    kind = "component"
    assetInfo = { string name = "Gramy" }
) {
    def Scope "Looks" {
        def Material "Pastel" {
            token outputs:surface.connect = </Gramy/Looks/Pastel/Surface.outputs:surface>
            def Shader "Surface" {
                uniform token info:id = "UsdPreviewSurface"
                color3f inputs:diffuseColor = (0.6, 0.8, 0.9)
                color3f inputs:diffuseColor.connect = </Gramy/Looks/Pastel/Color.outputs:rgb>
                float inputs:roughness = 0.9
                float inputs:metallic = 0
                float inputs:ior = 1.1
                token outputs:surface
            }
            def Shader "Color" {
                uniform token info:id = "UsdUVTexture"
                asset inputs:file = @GramyColor.png@
                token inputs:sourceColorSpace = "sRGB"
                token inputs:wrapS = "clamp"
                token inputs:wrapT = "clamp"
                float2 inputs:st.connect = </Gramy/Looks/Pastel/UV.outputs:result>
                float3 outputs:rgb
            }
            def Shader "UV" {
                uniform token info:id = "UsdPrimvarReader_float2"
                string inputs:varname = "st"
                float2 outputs:result
            }
        }
    }
    def Mesh "Body" (prepend apiSchemas = ["MaterialBindingAPI"]) {
        uniform token subdivisionScheme = "none"
        uniform token orientation = "rightHanded"
        rel material:binding = </Gramy/Looks/Pastel>
'''
    stage += f'        point3f[] points = [{tuples(points)}]\n'
    stage += f'        float3[] extent = [{tuples(np.array([points.min(axis=0),points.max(axis=0)]))}]\n'
    stage += '        int[] faceVertexCounts = ['+', '.join(['3']*len(faces))+']\n'
    stage += '        int[] faceVertexIndices = ['+', '.join(map(str,faces.ravel()))+']\n'
    stage += f'        normal3f[] normals = [{tuples(vertex_normals)}] (interpolation = "vertex")\n'
    stage += f'        texCoord2f[] primvars:st = [{tuples(vertex_uv)}] (interpolation = "vertex")\n'
    stage += '    }\n}\n'
    (directory/'Gramy.usda').write_text(stage)
    subprocess.run(['usdcat','Gramy.usda','-o','Gramy.usdc'],cwd=directory,check=True)
    subprocess.run(['usdzip','--arkitAsset','Gramy.usdc',str(OUTPUT)],cwd=directory,check=True)
    subprocess.run(['usdchecker','--arkit',str(OUTPUT)],check=True)
    print(f'{len(vertices):,} vertices, {len(faces):,} triangles; {OUTPUT.stat().st_size/1048576:.1f} MB')
    print(OUTPUT)


if __name__ == '__main__':
    OUTPUT.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='gramy-usdz-') as folder:
        export(Path(folder))
