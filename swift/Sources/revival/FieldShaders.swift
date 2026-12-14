let columnSteps = 4
let rowSteps = 2

let stemConstants: String = {
    let colors = stemPalette.map { "float3(\($0.color.x), \($0.color.y), \($0.color.z))" }.joined(separator: ", ")
    let order = stemStackOrder.map { "\($0)" }.joined(separator: ", ")
    return
        "constant float3 stemColors[\(stemPalette.count)] = { \(colors) };\nconstant float stemStack[\(stemPalette.count)] = { \(order) };"
}()

let stemStackOrder: [Float] = [4, 3, 1, 2, 0]

let fieldShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct Frame {
        float4x4 viewProjection;
        float4 camera;
        float2 jitter;
        int rowBase;
        uint rows;
        uint cols;
        float nowRow;
        float rowSpacing;
        float width;
        float heightScale;
        float time;
        float pastDecay;
        float titleOpacity;
        float creditOpacity;
        float fade;
        float ghostOpacity;
        float front;
        float crest;
        float4 panelRect;
        float panelOpacity;
        float projectionX;
        float projectionY;
        float peakCrest;
        float rippleRadius;
        float rippleAmp;
        float pulse;
        float hearing;
        float explode;
        float gainMix;
        float rowUnit;
        float clock60;
        float subframes;
    };

    struct FieldOut {
        float4 position [[position]];
        float3 world;
        float3 color;
        float row;
        float column;
        float height;
        float restored;
        float foam;
    };

    struct SceneOut {
        float4 color [[color(0)]];
    };

    struct ParticleOut {
        float4 position [[position]];
        float2 corner;
        float3 color;
        float alpha;
    };

    struct ParticleScene {
        float4 color [[color(0)]];
    };

    constant float lineScale = 2.0;

    static float settle(float h, float behind, float decay) {
        return h * exp(-behind * behind / (2.0 * decay * decay));
    }

    static float maxComponent(float3 c) {
        return max(max(c.r, c.g), c.b);
    }

    static float3 tone(float3 c) {
        return c / (1.0 + maxComponent(c));
    }

    static float3 encodeSRGB(float3 c) {
        c = saturate(c);
        return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, 12.92 * c, c <= 0.0031308);
    }

    static float3 untone(float3 c) {
        return c / max(1.0 - maxComponent(c), 1e-3);
    }

    static float rowLines(float row, float absoluteRow) {
        float rowWidth = max(fwidth(row) * lineScale, 1e-4);
        float lod = log2(max(rowWidth * 5.0, 1.0));
        float level = floor(lod);
        float blend = lod - level;
        float spacing0 = exp2(level);
        float spacing1 = spacing0 * 2.0;
        float d0 = abs(absoluteRow / spacing0 - round(absoluteRow / spacing0)) * spacing0 / rowWidth;
        float d1 = abs(absoluteRow / spacing1 - round(absoluteRow / spacing1)) * spacing1 / rowWidth;
        return mix(1.0 - smoothstep(0.4, 1.3, d0), 1.0 - smoothstep(0.4, 1.3, d1), blend);
    }

    static float columnLines(float column) {
        float width = max(fwidth(column) * lineScale, 1e-4);
        float d = abs(column / 4.0 - round(column / 4.0)) * 4.0 / width;
        return (1.0 - smoothstep(0.4, 1.3, d)) * (1.0 - smoothstep(0.5, 1.5, width));
    }

    static bool nearCut(float2 pixel, float distance, float time) {
        float noise = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715))) + time * 37.0);
        return noise > smoothstep(0.02, 0.15, distance);
    }

    constant uint columnSteps = \(columnSteps);
    constant uint rowSteps = \(rowSteps);

    static float catmullRom(float a, float b, float c, float d, float t) {
        return b + 0.5 * t * (c - a + t * (2.0 * a - 5.0 * b + 4.0 * c - d + t * (3.0 * (b - c) + d - a)));
    }

    static float sampleHeight(device const float* heights, uint cols, uint rows, float row, float column) {
        int r0 = int(floor(row)), c0 = int(floor(column));
        float fr = row - float(r0), fc = column - float(c0);
        float across[4];
        for (int i = 0; i < 4; i++) {
            uint r = uint(clamp(r0 - 1 + i, 0, int(rows) - 1)) * cols;
            float v0 = heights[r + uint(clamp(c0 - 1, 0, int(cols) - 1))];
            float v1 = heights[r + uint(clamp(c0, 0, int(cols) - 1))];
            float v2 = heights[r + uint(clamp(c0 + 1, 0, int(cols) - 1))];
            float v3 = heights[r + uint(clamp(c0 + 2, 0, int(cols) - 1))];
            across[i] = catmullRom(v0, v1, v2, v3, fc);
        }
        return max(catmullRom(across[0], across[1], across[2], across[3], fr), 0.0);
    }

    static float sampleLayer(device const float2* layer, uint cols, uint rows, float row, float column, float g) {
        int r0 = int(floor(row)), c0 = int(floor(column));
        float fr = row - float(r0), fc = column - float(c0);
        float across[4];
        for (int i = 0; i < 4; i++) {
            uint r = uint(clamp(r0 - 1 + i, 0, int(rows) - 1)) * cols;
            float v[4];
            for (int j = 0; j < 4; j++) {
                float2 pair = layer[r + uint(clamp(c0 - 1 + j, 0, int(cols) - 1))];
                v[j] = mix(pair.x, pair.y, g);
            }
            across[i] = catmullRom(v[0], v[1], v[2], v[3], fc);
        }
        return max(catmullRom(across[0], across[1], across[2], across[3], fr), 0.0);
    }

    static float3 sampleColor(device const float4* colors, uint cols, uint rows, float row, float column) {
        uint r0 = min(uint(row), rows - 1), r1 = min(r0 + 1, rows - 1);
        uint c0 = min(uint(column), cols - 1), c1 = min(c0 + 1, cols - 1);
        float fr = fract(row), fc = fract(column);
        float3 top = mix(colors[r0 * cols + c0].rgb, colors[r0 * cols + c1].rgb, fc);
        float3 bottom = mix(colors[r1 * cols + c0].rgb, colors[r1 * cols + c1].rgb, fc);
        return mix(top, bottom, fr);
    }

    struct WavePoint {
        float3 position;
        float height;
        float restored;
        float foam;
    };

    static float crestShape(float d) {
        float x = d - 6.0;
        float w = x < 0.0 ? 4.0 : 18.0;
        return exp(-x * x / (2.0 * w * w));
    }

    static WavePoint wavePoint(constant Frame& frame, device const float* after, device const float* before,
                               float dataRow, float relativeRow, float column, float front, float crest, float decay,
                               float rippleRadius, float rippleAmp) {
        float d = front - dataRow * frame.rowUnit;
        float restored = smoothstep(-3.0, 14.0, d);
        float a = sampleHeight(after, frame.cols, frame.rows, dataRow, column);
        float b = sampleHeight(before, frame.cols, frame.rows, dataRow, column);
        float h = settle(mix(b, a, restored), max(-relativeRow, 0.0) * frame.rowUnit, decay);
        float bump = crestShape(d);
        float lift = crest * bump * (0.45 + 1.1 * h);
        float lean = crest * 1.25 * smoothstep(0.25, 1.0, bump) * (0.35 + h);
        float along = abs(relativeRow) * frame.rowSpacing;
        float ring = (along - rippleRadius) / 0.14;
        float ripple = rippleAmp * 0.075 * exp(-0.5 * ring * ring) * (0.25 + h);
        WavePoint p;
        float x = (column / float(frame.cols - 1) - 0.5) * frame.width;
        p.position = float3(x, h * frame.heightScale + lift + ripple, -relativeRow * frame.rowSpacing - lean);
        p.height = h;
        p.restored = restored;
        float spray = exp(-(d - 4.0) * (d - 4.0) / 18.0);
        p.foam = spray * crest / frame.peakCrest;
        return p;
    }

    vertex FieldOut fieldVertex(uint vid [[vertex_id]],
                                constant Frame& frame [[buffer(0)]],
                                device const float* heights [[buffer(1)]],
                                device const float4* colors [[buffer(2)]],
                                device const float* before [[buffer(3)]]) {
        uint vertexColumns = (frame.cols - 1) * columnSteps + 1;
        float row = float(vid / vertexColumns) / float(rowSteps);
        float column = float(vid % vertexColumns) / float(columnSteps);
        float dataRow = float(frame.rowBase) + row;
        float relative = row - frame.nowRow;
        WavePoint now = wavePoint(frame, heights, before, dataRow, relative, column, frame.front, frame.crest, frame.pastDecay, frame.rippleRadius, frame.rippleAmp);
        FieldOut out;
        out.position = frame.viewProjection * float4(now.position, 1);
        out.position.xy += frame.jitter * out.position.w;
        out.world = now.position;
        out.color = sampleColor(colors, frame.cols, frame.rows, dataRow, column);
        out.row = row;
        out.column = column;
        out.height = now.height;
        out.restored = now.restored;
        out.foam = now.foam;
        return out;
    }

    fragment SceneOut fieldFragment(FieldOut in [[stage_in]], constant Frame& frame [[buffer(0)]]) {
        float distance = length(in.world - frame.camera.xyz);
        if (nearCut(in.position.xy, distance, frame.time)) {
            discard_fragment();
        }
        float line = max(rowLines(in.row, in.row + float(frame.rowBase)), 0.3 * columnLines(in.column));
        float h = in.height;
        float r = in.restored;
        float3 grey = float3(0.56, 0.58, 0.62);
        float3 tint = mix(grey, in.color, r);
        float3 surface = tint * mix(0.012 + 0.05 * h, 0.01 + 0.09 * h, r);
        float3 ridge = tint * mix(0.05 + 1.1 * pow(h, 1.5), 0.08 + 2.6 * pow(h, 1.5), r);
        float3 c = mix(surface, ridge, line) * (1.0 - 0.8 * frame.explode);
        float foam = saturate(in.foam);
        c += float3(1.0, 0.97, 0.93) * foam * foam * (0.06 + 2.0 * line + 0.5 * h);
        float now = in.row - frame.nowRow;
        if (now < 0) {
            c *= 0.75;
        }
        float rowWidth = max(fwidth(in.row) * lineScale, 1e-4);
        c *= 1.0 + frame.pulse * 1.6 * exp(-abs(now * frame.rowUnit) / 5.0);
        float playhead = 1.0 - smoothstep(0.6 + 1.2 * frame.pulse, 1.8 + 2.0 * frame.pulse, abs(now) / rowWidth);
        c = mix(c, float3(1.0, 0.97, 0.92) * (0.5 + 2.4 * h) * (1.0 + 2.5 * frame.pulse), playhead);
        float edge = 0.5 * frame.width - abs(in.world.x);
        c *= smoothstep(0.0, 0.7, edge);
        float fog = exp(-distance * 0.16);
        c = mix(float3(0.004, 0.005, 0.009), c, fog);
        SceneOut out;
        out.color = float4(tone(c), 1);
        return out;
    }

    fragment SceneOut ghostFragment(FieldOut in [[stage_in]], constant Frame& frame [[buffer(0)]]) {
        float distance = length(in.world - frame.camera.xyz);
        if (nearCut(in.position.xy, distance, frame.time)) {
            discard_fragment();
        }
        float line = rowLines(in.row, in.row + float(frame.rowBase));
        float h = in.height;
        float3 grey = float3(0.55, 0.57, 0.61) * (0.3 + 1.2 * h);
        float alpha = frame.ghostOpacity * mix(0.03, 0.42, line) * smoothstep(0.6, 1.0, in.restored) * (1.0 - saturate(in.foam));
        float edge = 0.5 * frame.width - abs(in.world.x);
        alpha *= smoothstep(0.0, 0.7, edge) * exp(-distance * 0.16);
        SceneOut out;
        out.color = float4(tone(grey) * alpha, alpha);
        return out;
    }

    struct LayerOut {
        float4 position [[position]];
        float3 world;
        float3 color;
        float row;
        float column;
        float height;
        float alpha;
    };

    \(stemConstants)

    static float layerLift(constant Frame& frame, uint stem) {
        float order = stemStack[stem];
        float e = smoothstep(0.08 * order, 0.6 + 0.08 * order, frame.explode);
        return e * (0.5 + 0.55 * order);
    }

    vertex LayerOut layerVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                constant Frame& frame [[buffer(0)]],
                                device const float2* layers [[buffer(1)]]) {
        uint vertexColumns = (frame.cols - 1) * columnSteps + 1;
        float row = float(vid / vertexColumns) / float(rowSteps);
        float column = float(vid % vertexColumns) / float(columnSteps);
        float dataRow = float(frame.rowBase) + row;
        float relative = row - frame.nowRow;
        device const float2* layer = layers + iid * frame.rows * frame.cols;
        float h = settle(sampleLayer(layer, frame.cols, frame.rows, dataRow, column, frame.gainMix), max(-relative, 0.0) * frame.rowUnit, frame.pastDecay);
        float restored = smoothstep(-3.0, 14.0, frame.front - dataRow * frame.rowUnit);
        float x = (column / float(frame.cols - 1) - 0.5) * frame.width;
        float3 p = float3(x, h * frame.heightScale + layerLift(frame, iid), -relative * frame.rowSpacing);
        LayerOut out;
        out.position = frame.viewProjection * float4(p, 1);
        out.position.xy += frame.jitter * out.position.w;
        out.world = p;
        out.color = stemColors[iid];
        out.row = row;
        out.column = column;
        out.height = h;
        out.alpha = smoothstep(0.0, 0.25, frame.explode) * restored * smoothstep(-130.0, -90.0, relative * frame.rowUnit) * (1.0 - smoothstep(170.0, 210.0, relative * frame.rowUnit));
        return out;
    }

    fragment ParticleScene layerFragment(LayerOut in [[stage_in]], constant Frame& frame [[buffer(0)]]) {
        float distance = length(in.world - frame.camera.xyz);
        float line = max(rowLines(in.row, in.row + float(frame.rowBase)), 0.3 * columnLines(in.column));
        float h = in.height;
        float3 c = in.color * mix(0.07 + 0.12 * h, 0.16 + 2.4 * pow(h, 1.5), line);
        float now = in.row - frame.nowRow;
        float rowWidth = max(fwidth(in.row) * lineScale, 1e-4);
        float playhead = 1.0 - smoothstep(0.6, 1.8, abs(now) / rowWidth);
        c = mix(c, in.color * (0.8 + 3.0 * h) + 0.25, playhead);
        float alpha = in.alpha * mix(0.12, 0.9, max(line, playhead));
        float edge = 0.5 * frame.width - abs(in.world.x);
        alpha *= smoothstep(0.0, 0.5, edge) * exp(-distance * 0.14);
        if (alpha < 0.003) discard_fragment();
        ParticleScene out;
        out.color = float4(tone(c) * alpha, alpha);
        return out;
    }

    static float hash(uint n) {
        n = (n << 13u) ^ n;
        n = n * (n * n * 15731u + 789221u) + 1376312589u;
        return float(n & 0x7fffffffu) / float(0x7fffffff);
    }

    static float3 sprayPosition(constant Frame& frame, device const float* after, device const float* before,
                                float2 birth, float2 birthNext, float dataRow, float relativeRow, float column,
                                float age, float3 kick) {
        WavePoint p = wavePoint(frame, after, before, dataRow, relativeRow, column, birth.x, birth.y, 10000.0, 0.0, 0.0);
        float speed = (birthNext.x - birth.x) * 60.0 * frame.rowSpacing / frame.rowUnit;
        float3 velocity = float3(kick.x, kick.y, -speed * kick.z);
        return p.position + velocity * age + float3(0, -1.6 * age * age, 0);
    }

    vertex ParticleOut sprayVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                                   constant Frame& frame [[buffer(0)]],
                                   device const float* heights [[buffer(1)]],
                                   device const float* before [[buffer(2)]],
                                   device const float2* track [[buffer(3)]]) {
        float life = 0.55 + 0.6 * hash(iid * 7u + 3u);
        float lifeFrames = life * 60.0;
        float ageFrames = fmod(frame.clock60 + 600.0 + hash(iid * 7u + 1u) * lifeFrames, lifeFrames);
        float birthFrame = frame.clock60 - ageFrames;
        int index = int(floor(birthFrame)) + 1;
        ParticleOut out;
        out.position = float4(0, 0, -2, 1);
        out.corner = float2(0);
        out.color = float3(0);
        out.alpha = 0;
        if (index < 1) return out;
        float2 birth = track[index];
        float2 birthNext = track[index + 1];
        float strength = birth.y / frame.peakCrest;
        if (strength < 0.08) return out;
        float column = hash(iid * 7u + 2u) * float(frame.cols - 1);
        float dataRow = (birth.x - 6.0 + (hash(iid * 7u + 4u) - 0.5) * 6.0) / frame.rowUnit;
        float age = ageFrames / 60.0;
        float3 kick = float3((hash(iid * 7u + 5u) - 0.5) * 0.5, 0.35 + 0.9 * hash(iid * 7u + 6u), 0.55 + 0.5 * hash(iid * 7u + 0u));
        float relativeNow = dataRow - float(frame.rowBase) - frame.nowRow;
        float3 p = sprayPosition(frame, heights, before, birth, birthNext, dataRow, relativeNow, column, age, kick);
        const float2 corners[6] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, -1), float2(1, 1), float2(-1, 1) };
        float2 corner = corners[vid];
        float size = (0.0045 + 0.004 * hash(iid * 7u + 8u)) * clamp(length(p - frame.camera.xyz) / 2.0, 0.12, 1.0);
        out.position = frame.viewProjection * float4(p, 1);
        float w = out.position.w;
        out.position.xy += corner * size * float2(frame.projectionX, frame.projectionY);
        out.position.xy += frame.jitter * w;
        out.corner = corner;
        float fadeLife = 1.0 - age / life;
        out.alpha = 0.8 * strength * fadeLife * fadeLife;
        out.color = mix(float3(1.0, 0.95, 0.88), float3(0.75, 0.85, 1.0), hash(iid * 7u + 9u));
        return out;
    }

    fragment ParticleScene sprayFragment(ParticleOut in [[stage_in]]) {
        float r = length(in.corner);
        float a = in.alpha * (1.0 - smoothstep(0.2, 1.0, r));
        if (a < 0.01) discard_fragment();
        ParticleScene out;
        out.color = float4(tone(in.color * 2.2) * a, a);
        return out;
    }

    kernel void accumulateFirst(texture2d<float> source [[texture(0)]],
                                texture2d<float, access::write> sum [[texture(1)]],
                                uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= sum.get_width() || gid.y >= sum.get_height()) return;
        sum.write(float4(untone(max(source.read(gid).rgb, 0.0)), 1), gid);
    }

    kernel void accumulate(texture2d<float> source [[texture(0)]],
                           texture2d<float, access::read_write> sum [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= sum.get_width() || gid.y >= sum.get_height()) return;
        sum.write(sum.read(gid) + float4(untone(max(source.read(gid).rgb, 0.0)), 1), gid);
    }

    kernel void resolve(texture2d<float> sum [[texture(0)]],
                        texture2d<float, access::write> target [[texture(1)]],
                        constant Frame& frame [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= target.get_width() || gid.y >= target.get_height()) return;
        target.write(float4(tone(sum.read(gid).rgb / frame.subframes), 1), gid);
    }

    kernel void bloomExtract(texture2d<float> source [[texture(0)]],
                             texture2d<float, access::write> target [[texture(1)]],
                             uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= target.get_width() || gid.y >= target.get_height()) return;
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 size = float2(target.get_width(), target.get_height());
        float2 uv = (float2(gid) + 0.5) / size;
        float2 step = 1.0 / float2(source.get_width(), source.get_height());
        float3 sum = float3(0);
        sum += untone(source.sample(s, uv + float2(-step.x, -step.y)).rgb);
        sum += untone(source.sample(s, uv + float2(step.x, -step.y)).rgb);
        sum += untone(source.sample(s, uv + float2(-step.x, step.y)).rgb);
        sum += untone(source.sample(s, uv + float2(step.x, step.y)).rgb);
        float3 c = sum * 0.25;
        float m = maxComponent(c);
        float knee = smoothstep(0.35, 1.6, m);
        target.write(float4(c * knee, 1), gid);
    }

    kernel void bloomDown(texture2d<float> source [[texture(0)]],
                          texture2d<float, access::write> target [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= target.get_width() || gid.y >= target.get_height()) return;
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 uv = (float2(gid) + 0.5) / float2(target.get_width(), target.get_height());
        target.write(source.sample(s, uv), gid);
    }

    constant float gaussian[7] = { 0.1974, 0.1747, 0.1210, 0.0656, 0.0278, 0.0092, 0.0024 };

    kernel void blurHorizontal(texture2d<float> source [[texture(0)]],
                               texture2d<float, access::write> target [[texture(1)]],
                               uint2 gid [[thread_position_in_grid]]) {
        int w = int(source.get_width());
        if (int(gid.x) >= w || gid.y >= source.get_height()) return;
        float3 sum = source.read(gid).rgb * gaussian[0];
        for (int i = 1; i < 7; i++) {
            sum += source.read(uint2(clamp(int(gid.x) - i * 2, 0, w - 1), gid.y)).rgb * gaussian[i];
            sum += source.read(uint2(clamp(int(gid.x) + i * 2, 0, w - 1), gid.y)).rgb * gaussian[i];
        }
        target.write(float4(sum, 1), gid);
    }

    kernel void blurVertical(texture2d<float> source [[texture(0)]],
                             texture2d<float, access::write> target [[texture(1)]],
                             uint2 gid [[thread_position_in_grid]]) {
        int h = int(source.get_height());
        if (gid.x >= source.get_width() || int(gid.y) >= h) return;
        float3 sum = source.read(gid).rgb * gaussian[0];
        for (int i = 1; i < 7; i++) {
            sum += source.read(uint2(gid.x, clamp(int(gid.y) - i * 2, 0, h - 1))).rgb * gaussian[i];
            sum += source.read(uint2(gid.x, clamp(int(gid.y) + i * 2, 0, h - 1))).rgb * gaussian[i];
        }
        target.write(float4(sum, 1), gid);
    }

    struct ScreenOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex ScreenOut screenVertex(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        ScreenOut out;
        out.position = float4(p * 2 - 1, 0, 1);
        out.uv = float2(p.x, 1 - p.y);
        return out;
    }

    fragment float4 compositeFragment(ScreenOut in [[stage_in]],
                                      constant Frame& frame [[buffer(0)]],
                                      texture2d<float> scene [[texture(0)]],
                                      texture2d<float> bloomNear [[texture(1)]],
                                      texture2d<float> bloomWide [[texture(2)]],
                                      texture2d<float> title [[texture(3)]],
                                      texture2d<float> credit [[texture(4)]],
                                      texture2d<float> panel [[texture(5)]],
                                      texture2d<float> hearTape [[texture(6)]],
                                      texture2d<float> hearRestored [[texture(7)]],
                                      texture2d<float> labels [[texture(8)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float3 hdr = untone(max(scene.sample(s, in.uv).rgb, 0.0));
        hdr += (bloomNear.sample(s, in.uv).rgb * 0.45 + bloomWide.sample(s, in.uv).rgb * 0.55) * (1.0 + 0.9 * frame.pulse);
        hdr *= 1.0 + 0.12 * frame.pulse;
        float2 centered = (in.uv - 0.5) * float2(1.6, 1.0);
        hdr *= mix(1.0, 0.7, smoothstep(0.45, 1.15, length(centered)));
        float m = max(maxComponent(hdr), 1e-5);
        float3 c = hdr * (1.0 - exp(-1.3 * m)) / m;
        c *= frame.fade;
        float2 local = (in.uv - frame.panelRect.xy) / (frame.panelRect.zw - frame.panelRect.xy);
        if (frame.panelOpacity > 0 && all(local >= 0.0) && all(local <= 1.0)) {
            float4 p = panel.sample(s, local) * frame.panelOpacity * frame.fade;
            c = c * (1.0 - p.a) + p.rgb;
        }
        float4 hear = mix(hearTape.sample(s, in.uv), hearRestored.sample(s, in.uv), frame.hearing) * 0.9 * saturate(frame.time - 1.0);
        float4 text = (title.sample(s, in.uv) * frame.titleOpacity + credit.sample(s, in.uv) * frame.creditOpacity + hear + labels.sample(s, in.uv) * smoothstep(0.72, 0.97, frame.explode)) * frame.fade;
        c = c * (1.0 - text.a) + text.rgb;
        return float4(encodeSRGB(c), 1);
    }
    """
