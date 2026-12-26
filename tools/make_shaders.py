#!/usr/bin/env python3
"""Writes Resources/Shaders/*.usda, the RealityKit shader graphs for worlds, rings, suns and air.

They are MaterialX graphs in plain USD text, so the app needs no Metal toolchain to build.
Edit the formulas here and run: python3 tools/make_shaders.py
"""
import pathlib

USD = {"float": "float", "vector2": "float2", "vector3": "float3", "color3": "color3f", "color4": "color4f"}
WIDTH = {"float": 1, "vector2": 2, "vector3": 3, "color3": 3, "color4": 4}


def lit(t, v):
    if t == "float":
        return repr(float(v))
    v = [v] * WIDTH[t] if isinstance(v, (int, float)) else v
    return "(" + ", ".join(repr(float(x)) for x in v) + ")"


class Val:
    def __init__(self, g, t, path):
        self.g, self.t, self.path = g, t, path

    def _bin(self, op, o, swap=False):
        a, b = (o, self) if swap else (self, o)
        return self.g.binary(op, a, b)
    def __add__(self, o): return self._bin("add", o)
    def __radd__(self, o): return self._bin("add", o)
    def __sub__(self, o): return self._bin("subtract", o)
    def __rsub__(self, o): return self._bin("subtract", o, True)
    def __mul__(self, o): return self._bin("multiply", o)
    def __rmul__(self, o): return self._bin("multiply", o)
    def __truediv__(self, o): return self._bin("divide", o)


class Graph:
    def __init__(self, name):
        self.name, self.nodes, self.inputs, self.n = name, [], [], 0

    def node(self, info, t, out="out", **inputs):
        self.n += 1
        name = f"n{self.n}"
        lines = [f'            uniform token info:id = "{info}"']
        for key, (it, v) in inputs.items():
            if isinstance(v, Val):
                lines.append(f"            {USD.get(it, it)} inputs:{key}.connect = <{v.path}>")
            elif isinstance(v, str):
                lines.append(f'            string inputs:{key} = "{v}"')
            else:
                lines.append(f"            {USD[it]} inputs:{key} = {lit(it, v)}")
        lines.append(f"            {USD[t]} outputs:{out}")
        self.nodes.append(f'        def Shader "{name}"\n        {{\n' + "\n".join(lines) + "\n        }\n")
        return Val(self, t, f"/Root/{self.name}/{name}.outputs:{out}")

    def param(self, name, t, default):
        self.inputs.append(f"        {USD[t]} inputs:{name} = {lit(t, default)}")
        return Val(self, t, f"/Root/{self.name}.inputs:{name}")

    def color(self, name, default):
        """A colour that the app sets as three numbers."""
        return self.node("ND_convert_vector3_color3", "color3", **{"in": ("vector3", self.param(name, "vector3", default))})

    def texture(self, name, t="color3", wrap="periodic"):
        self.inputs.append(f"        asset inputs:{name}")
        uv = self.node("ND_texcoord_vector2", "vector2")
        return self.node(f"ND_image_{t}", t, file=("asset", Val(self, "asset", f"/Root/{self.name}.inputs:{name}")),
                         texcoord=("vector2", uv), uaddressmode=("string", wrap), vaddressmode=("string", "clamp"))

    def binary(self, op, a, b):
        ta = a.t if isinstance(a, Val) else None
        tb = b.t if isinstance(b, Val) else None
        t = ta if ta and ta != "float" else (tb if tb and tb != "float" else "float")
        if t == "float":
            return self.node(f"ND_{op}_float", "float", in1=("float", a), in2=("float", b))
        if op in ("multiply", "divide") and tb in ("float", None):
            return self.node(f"ND_{op}_{t}FA", t, in1=(t, a), in2=("float", b))
        if op == "multiply" and ta in ("float", None):
            return self.node(f"ND_{op}_{t}FA", t, in1=(t, b), in2=("float", a))
        if ta == "float": a = self.splat(a, t)
        if tb == "float": b = self.splat(b, t)
        return self.node(f"ND_{op}_{t}", t, in1=(t, a), in2=(t, b))

    def splat(self, v, t): return self.node(f"ND_combine3_{t}", t, in1=("float", v), in2=("float", v), in3=("float", v))
    def combine(self, t, a, b, c): return self.node(f"ND_combine3_{t}", t, in1=("float", a), in2=("float", b), in3=("float", c))
    def dot(self, a, b): return self.node("ND_dotproduct_vector3", "float", in1=("vector3", a), in2=("vector3", b))
    def cross(self, a, b): return self.node("ND_crossproduct_vector3", "vector3", in1=("vector3", a), in2=("vector3", b))
    def norm(self, a): return self.node("ND_normalize_vector3", "vector3", **{"in": ("vector3", a)})
    def length(self, a): return self.node("ND_magnitude_vector3", "float", **{"in": ("vector3", a)})
    def clamp(self, a, lo=0, hi=1): return self.node("ND_clamp_float", "float", **{"in": ("float", a), "low": ("float", lo), "high": ("float", hi)})
    def smooth(self, a, lo, hi): return self.node("ND_smoothstep_float", "float", **{"in": ("float", a), "low": ("float", lo), "high": ("float", hi)})
    def pow(self, a, b): return self.node("ND_power_float", "float", in1=("float", a), in2=("float", b))
    def mix(self, t, bg, fg, m): return self.node(f"ND_mix_{t}", t, bg=(t, bg), fg=(t, fg), mix=("float", m))
    def greater(self, a, b, yes, no):
        return self.node("ND_ifgreater_float", "float", value1=("float", a), value2=("float", b), in1=("float", yes), in2=("float", no))
    def position(self): return self.node("ND_position_vector3", "vector3", space=("string", "world"))
    def normal(self): return self.norm(self.node("ND_normal_vector3", "vector3", space=("string", "world")))
    def tangent(self): return self.norm(self.node("ND_tangent_vector3", "vector3", space=("string", "world")))
    def camera(self): return self.node("ND_realitykit_cameraposition_vector3", "vector3")
    def split(self, v, t, i):
        self.n += 1
        name = f"n{self.n}"
        outs = {"color4": ["outr", "outg", "outb", "outa"], "vector3": ["outx", "outy", "outz"], "color3": ["outr", "outg", "outb"]}[t]
        body = f'            uniform token info:id = "ND_separate{len(outs)}_{t}"\n            {USD[t]} inputs:in.connect = <{v.path}>\n'
        body += "".join(f"            float outputs:{o}\n" for o in outs)
        self.nodes.append(f'        def Shader "{name}"\n        {{\n{body}        }}\n')
        return [Val(self, "float", f"/Root/{self.name}/{name}.outputs:{o}") for o in outs]

    def finish(self, color, opacity=None, threshold=0.0):
        s = ['            uniform token info:id = "ND_realitykit_unlit_surfaceshader"',
             "            bool inputs:applyPostProcessToneMap = 0",
             f"            color3f inputs:color.connect = <{color.path}>"]
        if opacity:
            s += [f"            float inputs:opacity.connect = <{opacity.path}>", "            bool inputs:hasPremultipliedAlpha = 0",
                  f"            float inputs:opacityThreshold = {threshold}"]
        s.append("            token outputs:out")
        text = "#usda 1.0\n(\n    defaultPrim = \"Root\"\n    metersPerUnit = 1\n    upAxis = \"Y\"\n)\n\ndef Xform \"Root\"\n{\n"
        text += f'    def Material "{self.name}"\n    {{\n' + "\n".join(self.inputs)
        text += f"\n        token outputs:mtlx:surface.connect = </Root/{self.name}/Surface.outputs:out>\n\n"
        text += "\n".join(self.nodes) + '\n        def Shader "Surface"\n        {\n' + "\n".join(s) + "\n        }\n    }\n}\n"
        pathlib.Path(f"Resources/Shaders/{self.name}.usda").write_text(text)


def lens(g, p, cam):
    """1 inside the Lens (a cone from the camera), 0 outside."""
    direction, cosine = g.param("LensDirection", "vector3", (0, 0, -1)), g.param("LensCos", "float", 2)
    return g.greater(g.dot(g.norm(p - cam), direction), cosine, 1, 0)


def world():
    g = Graph("World")
    p, cam, n0 = g.position(), g.camera(), g.normal()
    sun = g.param("SunPosition", "vector3", (0, 0, 0))
    light = g.norm(sun - p)
    view = g.norm(cam - p)
    axis = g.param("Axis", "vector3", (0, 1, 0))
    # Relief from a tangent-space normal map. East is worked out from the pole, so meshes need no tangents.
    tan = g.norm(g.cross(axis, n0))
    bit = g.cross(n0, tan)
    relief = g.param("Relief", "float", 0)
    nx, ny, _ = g.split(g.texture("NormalMap", "vector3"), "vector3", 0)
    n = g.norm(n0 + tan * ((nx * 2 - 1) * relief) + bit * ((ny * 2 - 1) * relief))
    ndl0, ndl = g.dot(n0, light), g.dot(n, light)
    soft = g.param("Softness", "float", 0.05)  # wider twilight for worlds with air
    day = g.clamp((ndl + soft) / (soft + 1)) * g.smooth(ndl0, -0.12, 0.06)
    base = g.texture("ColorMap") * g.color("Tint", (1, 1, 1))
    # The shadow that rings throw on their planet.
    centre = g.param("Centre", "vector3", (0, 0, 0))
    inner, outer = g.param("RingInner", "float", 0), g.param("RingOuter", "float", 0)
    along = g.dot(centre - p, axis) / g.dot(light, axis)
    hit = g.length((p + light * along) - centre)
    ring = g.greater(along, 0, 1, 0) * g.greater(hit, inner, 1, 0) * g.greater(outer, hit, 1, 0)
    day = day * (1 - ring * 0.6)
    # Suns light themselves, and look dimmer and redder towards the edge.
    glowing, facing = g.param("Glowing", "float", 0), g.clamp(g.dot(n0, view))
    own = (0.35 + g.pow(facing, 0.6) * 0.65) * g.param("Brightness", "float", 1.6)
    color = base * g.mix("float", day * g.param("Sunlight", "float", 1.35) + g.param("Ambient", "float", 0.02), own, glowing)
    color = color + g.color("EdgeColor", (1, 0.35, 0.05)) * (g.pow(1 - facing, 3) * 0.9 * glowing)
    # Sunlight glinting off water; the map is roughness, so dark is shiny.
    rough, _, _ = g.split(g.texture("RoughnessMap"), "color3", 0)
    glint = g.pow(g.clamp(g.dot(n0, g.norm(light + view))), 90) * (1 - rough) * g.clamp(ndl0) * g.param("Glint", "float", 0)
    color = color + g.splat(glint, "color3")
    # City lights.
    color = color + g.texture("NightMap") * ((1 - g.smooth(ndl0, -0.18, 0.08)) * g.param("Night", "float", 0))
    # Air seen edge-on.
    edge = g.pow(1 - g.clamp(g.dot(n0, view)), 3.2)
    color = color + g.color("AirColor", (0.3, 0.6, 1)) * (edge * g.smooth(ndl0, -0.25, 0.5) * g.param("Air", "float", 0))
    inside = lens(g, p, cam)
    thermal = g.texture("ThermalMap") * (0.55 + g.clamp(g.dot(n0, view)) * 0.45)
    color = g.mix("color3", color, thermal, inside * g.param("Thermal", "float", 0))
    opacity = 1 - inside * g.param("Cut", "float", 0)
    g.finish(color, opacity, 0.5)


def star():
    g = Graph("Star")
    p, cam, n = g.position(), g.camera(), g.normal()
    facing = g.clamp(g.dot(n, g.norm(cam - p)))
    # Real suns look dimmer and redder towards the edge.
    dim = 0.35 + g.pow(facing, 0.6) * 0.65
    color = g.texture("ColorMap") * g.color("Tint", (1, 1, 1)) * (dim * g.param("Brightness", "float", 1.6))
    color = color + g.color("EdgeColor", (1, 0.35, 0.05)) * (g.pow(1 - facing, 3) * 0.9)
    inside = lens(g, p, cam)
    color = g.mix("color3", color, g.texture("ThermalMap"), inside * g.param("Thermal", "float", 0))
    g.finish(color, 1 - inside * g.param("Cut", "float", 0), 0.5)


def air():
    """A thin shell just above the surface: bright on the day side, gone at its own outer edge."""
    g = Graph("Air")
    p, cam, n = g.position(), g.camera(), g.normal()
    light = g.norm(g.param("SunPosition", "vector3", (0, 0, 0)) - p)
    facing = g.clamp(g.dot(n, g.norm(cam - p)))
    ndl = g.dot(n, light)
    glow = g.smooth(facing, 0, 0.42) * (1 - g.smooth(facing, 0.3, 0.75))
    sunset = g.smooth(ndl, -0.25, 0.05) * (1 - g.smooth(ndl, 0.05, 0.35))
    color = g.mix("color3", g.color("AirColor", (0.3, 0.6, 1)), g.color("SunsetColor", (1, 0.45, 0.2)), sunset * 0.6)
    g.finish(color, glow * g.smooth(ndl, -0.25, 0.35) * g.param("Air", "float", 0.8) * (1 - lens(g, p, cam) * g.param("Cut", "float", 0)))


def clouds():
    g = Graph("Clouds")
    p, cam, n = g.position(), g.camera(), g.normal()
    ndl = g.dot(n, g.norm(g.param("SunPosition", "vector3", (0, 0, 0)) - p))
    cover, _, _ = g.split(g.texture("ColorMap"), "color3", 0)
    shade = g.clamp((ndl + 0.1) / 1.1) * 1.3 + 0.015
    hide = 1 - lens(g, p, cam) * g.param("Cut", "float", 0)
    g.finish(g.splat(shade, "color3"), cover * g.param("Cover", "float", 0.9) * hide)


def rings():
    g = Graph("Rings")
    p = g.position()
    centre, radius = g.param("Centre", "vector3", (0, 0, 0)), g.param("Radius", "float", 1)
    light = g.norm(g.param("SunPosition", "vector3", (0, 0, 0)) - p)
    to = centre - p
    along = g.dot(to, light)
    miss = g.length(to - light * along)
    # The planet's shadow falls across its rings.
    lit_ = 1 - g.greater(along, 0, 1, 0) * (1 - g.smooth(miss, radius * 0.97, radius * 1.04))
    tex = g.texture("ColorMap", "color4", "clamp")
    r, gg, b, a = g.split(tex, "color4", 0)
    color = g.combine("color3", r, gg, b) * g.color("Tint", (1, 1, 1)) * (lit_ * 1.15 + 0.03)
    g.finish(color, a * g.param("Opacity", "float", 1))


pathlib.Path("Resources/Shaders").mkdir(parents=True, exist_ok=True)
for make in (world, star, air, clouds, rings):
    make()


def lab():
    def one(name, info, t="color3", texcoord="texcoord", **more):
        g = Graph("Lab" + name)
        g.inputs.append("        asset inputs:ColorMap")
        v = g.node(info, t, file=("asset", Val(g, "asset", f"/Root/Lab{name}.inputs:ColorMap")), **more)
        if t == "color4":
            r, a, b, _ = g.split(v, "color4", 0)
            v = g.combine("color3", r, a, b)
        g.finish(v)
    one("Bare", "ND_image_color3")
    one("Four", "ND_image_color4")
    one("Vec", "ND_RealityKitTexture2D_color3")
    g = Graph("LabKit")
    g.inputs.append("        asset inputs:ColorMap")
    uv = g.node("ND_texcoord_vector2", "vector2")
    g.finish(g.node("ND_RealityKitTexture2D_color3", "color3", file=("asset", Val(g, "asset", "/Root/LabKit.inputs:ColorMap")), texcoord=("vector2", uv),
                    u_wrap_mode=("string", "repeat"), v_wrap_mode=("string", "clamp_to_edge")))
    g = Graph("LabTex"); g.finish(g.texture("ColorMap"))
    g = Graph("LabUV"); g.nodes.append(""); uv = g.node("ND_texcoord_vector2", "vector2")
    g.finish(g.node("ND_combine3_color3", "color3", in1=("float", g.node("ND_dotproduct_vector2", "float", in1=("vector2", uv), in2=("vector2", (1, 0)))),
                    in2=("float", g.node("ND_dotproduct_vector2", "float", in1=("vector2", uv), in2=("vector2", (0, 1)))), in3=("float", 0)))


lab()
