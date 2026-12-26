/// Runtime compilation keeps the same Metal program available to SwiftPM,
/// the packaged app and headless snapshot tests without a metallib build step.
enum RideShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct PackedVertex {
        packed_float3 p;
        uint tint;
        char4 normal;
    };
    struct Frame {
        float4x4 projection;
        float4x4 light;
        float4x4 bikeLight;
        float4x4 bike;
        float4 eye;
        float4 sun;
        float4 across;
        float4 above;
        float4 forward;
        float4 horizon;
        float4 zenith;
        uint4 jersey;
        float4 atmosphere;
        float4 underglow;
        uint uhd;
    };
    float3 underglowAt(float3 p, constant Frame& f) {
        if (!any(f.underglow.rgb > 0) || abs(p.y) >= 0.36) return float3(0);
        float2 offset = float2(4.0*p.x, 2.5*(p.z-f.underglow.w));
        float intensity = 0.35*exp(-dot(offset,offset))*(1.0-smoothstep(0.06,0.36,abs(p.y)));
        return f.underglow.rgb * intensity;
    }
    struct SceneVertex {
        float4 position [[position]];
        float3 world;
        float3 normal;
        half3 color;
        int joint [[flat]];
        uint material [[flat]];
    };
    struct SkyVertex {
        float4 position [[position]];
        float3 ray;
        float2 uv;
    };

    vertex SkyVertex sky_vertex(uint vid [[vertex_id]], constant Frame& f [[buffer(1)]]) {
        float2 p = float2(vid == 2 ? 3 : -1, vid == 1 ? 3 : -1);
        return {float4(p, 0, 1), f.forward.xyz + p.x*f.across.xyz + p.y*f.above.xyz, p};
    }
    float sunlight(float4 shadePos, depth2d<float> depth, float bias);

    // Softbox spill on a continuous studio sweep. Keep the floor in bike
    // coordinates so both contact patches follow the rotating wheelbase.
    float3 studio(SkyVertex in, constant Frame& f, depth2d<float> bike) {
        float2 uv = in.uv;
        float2 edge = (uv-float2(-0.15,0.12))*float2(0.82,0.96);
        float fill = exp(-1.35*dot(edge,edge));
        float3 sky = mix(float3(0.118,0.177,0.248),float3(0.68,0.76,0.80),fill);
        sky += float3(0.058,0.043,0.032) * smoothstep(0.25,1.0,uv.y);
        if (f.horizon.w > 0 || in.ray.y >= -0.02) return sky;
        float3 p = f.eye.xyz - in.ray * (f.eye.y / in.ray.y);
        float r = length(p.xz);
        float floorMask = 1.0 - smoothstep(0.6,2.8,r);
        if (floorMask == 0) return sky;
        float3 floor = mix(float3(0.34,0.43,0.53),float3(0.62,0.69,0.73),smoothstep(-1.4,1.1,-p.z));
        floor += float3(0.12,0.15,0.15)*(1.0-smoothstep(0.002,0.006,abs(r-1.09)));
        float4 shadowPoint = f.bikeLight*float4(p,1);
        float lit = 0;
        for (int i=0; i<12; ++i) {
            float t = float(i)*2.399963;
            float2 o = float2(cos(t),sin(t)) * (0.008*sqrt(float(i)));
            lit += sunlight(shadowPoint + float4(o,0,0),bike,0.00052);
        }
        float3 local = (f.bike*float4(p,1)).xyz;
        float2 tire = float2(local.x*12.0,(local.z-(local.z > 0 ? f.atmosphere.z : f.atmosphere.w))*5.2);
        float2 bikeArea = local.xz * float2(2.6,1.15);
        float occ = 0.26*exp(-dot(bikeArea,bikeArea)) + 0.52*exp(-dot(tire,tire));
        floor *= (0.66 + lit*(0.34/12.0)) * (1.0-occ);
        floor += underglowAt(local,f);
        return mix(sky, floor, floorMask);
    }

    float hashCell(float2 p) {
        float3 v = fract(float3(p.xyx)*float3(0.1031,0.11369,0.13787));
        v += dot(v,v.yzx+19.19);
        return fract((v.x+v.y)*v.z);
    }
    float cloudLayer(float2 p) {
        float2 i = floor(p), t = fract(p);
        t = t*t*(3.0-2.0*t);
        return mix(mix(hashCell(i),hashCell(i+float2(1,0)),t.x),
                   mix(hashCell(i+float2(0,1)),hashCell(i+1.0),t.x),t.y);
    }

    fragment half4 sky_fragment(SkyVertex in [[stage_in]], constant Frame& f [[buffer(1)]],
                               depth2d<float> bike [[texture(1)]]) {
        if (f.eye.w == 0) return half4(half3(studio(in,f,bike)),1);
        float3 v = normalize(in.ray);
        float h = saturate(v.y * 1.98);
        float3 sky = mix(f.horizon.rgb, f.zenith.rgb, sqrt(h));
        if (f.horizon.w > 0.9 && f.atmosphere.x < 0.7 && h > 0.08) {
            float2 star = v.xz / (0.25 + v.y) * 112.0;
            float seed = fract(sin(dot(floor(star),float2(53.76,12.42)))*3527.25);
            sky += step(0.989,seed)*(1.0-smoothstep(0.02,0.17,length(fract(star)-0.5)))*0.82;
        }
        // A low bank breaks up bare horizons between mapped buildings.
        // Live conditions control the cover. The clear default leaves a
        // few high streaks above the modeled cloud layer on virtual routes.
        if (h > 0.0 && (f.atmosphere.w > 0 || f.horizon.w < 0.9)) {
            float cover = f.atmosphere.w > 0 ? f.atmosphere.x : 0.26;
            float2 uv = v.xz / (0.12 + max(v.y,0.0)) + float2(f.sun.w * 0.009,0.0);
            float band = cloudLayer(uv*1.7)*0.58 + cloudLayer(uv*3.7)*0.29 + cloudLayer(uv*8.1)*0.13;
            float cloud = smoothstep(0.84,0.99,band + cover*0.77);
            float edge = smoothstep(0.78,0.86,band+cover*0.77) - cloud;
            float3 veil = f.horizon.rgb * (0.63+band*0.45) + 0.082*(1.0-f.atmosphere.y);
            float weight = smoothstep(0.0,0.23,h)*(0.36+0.64*cover);
            sky = mix(sky,veil,(cloud+0.29*edge)*weight);
        }
        if (f.uhd != 0) {
            // Use the shadow caster direction for both the solar disc and
            // the broad aureole. Cloud cover softens the direct light.
            float alignment = saturate(dot(v,f.sun.xyz));
            float sun = (1.0 - f.horizon.w) * (1.0 - smoothstep(0.28,0.86,f.atmosphere.x));
            float3 glow = mix(float3(1.0,0.83,0.56),float3(1.0,0.42,0.14),f.zenith.w);
            sky += glow * sun * (0.18*pow(alignment,9.0) + 0.46*pow(alignment,110.0));
            sky = mix(sky, float3(1.0,1.0,0.96), sun*smoothstep(0.99965,0.99978,alignment));
            return half4(half3(sky),1);
        }
        float glare = f.atmosphere.y > 0 || f.atmosphere.x > 0.67 ? 0 : saturate(dot(v,normalize(float3(0.56,0.34,-1.0))));
        sky += float3(0.95,0.63,0.21)*pow(glare,35.0)*0.46;
        sky = mix(sky, float3(1.0,1.0,0.92), smoothstep(0.99927,0.99939,glare));
        return half4(half3(sky),1);
    }
    // Matching deformation in the depth and colour passes. The closed
    // position of each upper lid vertex is relative to the open pose.
    PackedVertex animate(PackedVertex v, constant Frame& f, constant float4x4* joints) {
        int joint = int(v.normal.w);
        bool thigh = joint == 9 || joint == 12;
        bool calf = joint == 10 || joint == 13;
        bool upper = joint == 16 || joint == 19;
        bool forearm = joint == 17 || joint == 20;
        if (thigh || calf || upper || forearm) {
            // RiderMesh packs muscle weight in the length of the normal.
            // Unit vectors quantize to at least 124. Skip these before
            // reading rider matrices, since parked mirrors also use slot 9.
            float3 n = float3(v.normal.xyz);
            float len = length(n);
            if (len < 124.0) {
                float weight = saturate((124.0-len)/49.0);
                n /= len;
                // Resolve crank phase in bike space for each rider. This
                // also works when the bike leans, or the camera orbits.
                float3 crank = joints[8][1].xyz;
                float side = (joint == 9 || joint == 10 || joint == 16 || joint == 17) ? 1.0 : -1.0;
                float forward = -side*dot(crank,joints[4][2].xyz);
                float height = side*dot(crank,joints[4][1].xyz);
                float activation;
                if (thigh) {
                    // Quadriceps load early. The hamstrings take over as
                    // the pedal passes through the bottom of its travel.
                    float quad = 0.90*forward + 0.43*height;
                    float ham = -0.56*forward - 0.83*height;
                    activation = mix(ham,quad,smoothstep(-0.4,0.12,n.z));
                } else if (calf) {
                    activation = 0.74*forward - 0.67*height;
                } else {
                    // The elbows flex as the rider tucks. Bracing is
                    // strongest on the arm opposite the driving leg.
                    int arm = upper ? joint : joint-1;
                    float bend = 1.0-dot(joints[arm][1].xyz,joints[arm+1][1].xyz);
                    activation = saturate(2.0*bend) - 0.24*forward;
                }
                float excursion = thigh ? 0.0058 : calf ? 0.0048 : upper ? 0.0036 : 0.0026;
                float flex = weight * smoothstep(-0.2,1.0,activation);
                float3 radial = normalize(float3(v.p.x,0,v.p.z));
                v.p.x += radial.x*excursion*flex;
                v.p.z += radial.z*excursion*flex;
                // Steepen the slopes either side of the contracting
                // muscle so the highlight follows the changing outline.
                v.normal.xyz = char3(normalize(n+(n-radial)*(0.55*flex))*126.0);
            }
        }
        if (v.normal.w == 15 && (v.tint & 0x0c000000u) == 0x0c000000u) {
            v.p.y += float(v.normal.x) * (0.016 / 126.0) * f.above.w;
            v.p.z += float(v.normal.y) * (0.016 / 126.0) * f.above.w;
            v.normal.xy = char2(0);
        }
        return v;
    }
    vertex float4 shadow_vertex(uint vid [[vertex_id]],
            const device PackedVertex* verts [[buffer(0)]],
            constant Frame& f [[buffer(1)]],
            constant float4x4* joints [[buffer(2)]]) {
        PackedVertex v = animate(verts[vid],f,joints);
        float4 p = joints[int(v.normal.w)] * float4(v.p,1);
        return (v.normal.w > 3 ? f.bikeLight : f.light) * p;
    }

    vertex SceneVertex scene_vertex(uint vid [[vertex_id]],
            const device PackedVertex* verts [[buffer(0)]],
            constant Frame& f [[buffer(1)]],
            constant float4x4* joints [[buffer(2)]]) {
        PackedVertex v = animate(verts[vid],f,joints);
        int joint = int(v.normal.w);
        float4x4 pose = joints[joint];
        float4 world = pose * float4(v.p,1.0);
        float3 normal = normalize((pose * float4(float3(v.normal.xyz),0)).xyz);
        uint rgb = ((v.tint & 0x01000000u) != 0 && f.jersey.x != 0) ? f.jersey.x : v.tint;
        half3 color = half3((rgb >> 16)&255, (rgb >> 8)&255, rgb&255) / 255.0h;
        return {f.projection * world, world.xyz, normal, color, joint, v.tint >> 24};
    }

    float sunlight(float4 shadePos, depth2d<float> depth, float bias) {
        float3 shade = shadePos.xyz;
        float edge = max(abs(shade.x),abs(shade.y));
        if (edge >= 1.0 || shade.z < 0.0 || shade.z > 1.0) return 1.0;
        constexpr sampler s(coord::normalized, address::clamp_to_edge,
                            filter::linear, compare_func::greater_equal);
        float2 uv = shade.xy * float2(0.5,-0.5) + 0.5;
        float lit = depth.sample_compare(s,uv,shade.z+bias);
        return mix(lit,1.0,smoothstep(0.71,1.0,edge));
    }

    // Two staggered rings of hardware-filtered depth comparisons. A fixed
    // pattern in light space keeps edges stable in motion. Reversed Z means
    // larger values are closer to the light, including the receiver bias.
    float softSunlight(float4 p, depth2d<float> depth, float bias, float radius) {
        float edge = max(abs(p.x),abs(p.y));
        if (edge >= 1.0 || p.z < 0.0 || p.z > 1.0) return 1.0;
        constexpr sampler s(coord::normalized, address::clamp_to_edge,
                            filter::linear, compare_func::greater_equal);
        float2 uv = p.xy * float2(0.5,-0.5) + 0.5;
        float z = p.z + bias;
        float scale = radius / float(depth.get_width());
        constexpr float2 taps[] = {
            float2(0.50,0), float2(0,0.50), float2(-0.50,0), float2(0,-0.50),
            float2(0.924,0.383), float2(0.383,0.924), float2(-0.383,0.924), float2(-0.924,0.383),
            float2(-0.924,-0.383), float2(-0.383,-0.924), float2(0.383,-0.924), float2(0.924,-0.383)
        };
        float lit = 2.0 * depth.sample_compare(s,uv,z);
        for (int i=0; i<12; ++i) {
            lit += (i < 4 ? 1.5 : 1.0) * depth.sample_compare(s,uv + taps[i]*scale,z);
        }
        return mix(lit/16.0,1.0,smoothstep(0.71,1.0,edge));
    }

    // Combine sky and ground bounce with sunlight in linear light. The
    // palette and drawable are display-encoded, as in the original shader.
    float3 daylight(float3 n, float lambert, float lit, constant Frame& f) {
        float3 sky = float3(0.38,0.48,0.63) * mix(float3(1),f.horizon.rgb,0.32);
        float3 ground = float3(0.29,0.235,0.22);
        float3 fill = mix(ground,sky,n.y*0.5+0.5);
        float exposure = 1.0 + 1.6*(1.0-smoothstep(0.16,0.65,f.sun.y));
        float diffuse = smoothstep(-0.14,0.22,lambert) * (0.12 + 0.88*saturate(lambert*exposure));
        float3 sun = mix(float3(0.99,0.83,0.55),float3(1.17,0.66,0.32),f.zenith.w);
        float3 clear = fill + sun * (diffuse*lit);
        float3 cloudy = float3(0.72,0.78,0.86) * (0.72 + 0.28*n.y);
        return sqrt(mix(clear,cloudy,0.82*f.atmosphere.x));
    }

    float3 ocean(float3 world, float distance, constant Frame& f) {
        float blue = smoothstep(120.0,590.0,distance);
        float3 water = mix(float3(0.05,0.78,0.79),float3(0.02,0.49,0.79),blue);
        float2 coord = world.xz * float2(0.08,0.88);
        float phase = f.sun.w;
        float stripe = sin(coord.y*2.7 + sin(coord.x*2.1) + phase)
                     + sin(coord.y*1.1 + coord.x + phase*0.36)
                     + cos(coord.y*1.3 + sin(coord.x*2.9) - phase);
        float roughness = 1.0 - smoothstep(0.21,2.1,fwidth(coord.y));
        float3 v = normalize(world-f.eye.xyz);
        float glint = pow(saturate(dot(v,normalize(float3(0.63,-0.27,-1)))),32.0);
        if (f.uhd != 0) {
            float3 normal = normalize(float3(0.035*stripe,1,0.07*stripe)*float3(roughness,1,roughness));
            float3 reflected = reflect(v,normal);
            glint = pow(saturate(dot(reflected,f.sun.xyz)),72.0) * (1.0-f.atmosphere.x);
            water = mix(water,f.horizon.rgb,0.42*pow(1.0-saturate(-v.y),4.0));
        }
        float foam = smoothstep(1.75,2.35,stripe)*roughness;
        water += (foam+glint*0.27)*float3(0.56,0.38,0.25);
        return mix(water,float3(0.70,0.88,0.96),smoothstep(230.0,1400.0,distance));
    }

    struct SmokeSource {
        float4 mouth, tip, side, rear;
    };
    struct SmokeVertex {
        float4 position [[position]];
        float2 uv;
        float opacity;
    };

    // A continuous thin wisp at the ember and a broader exhale after each draw.
    // Evaluate age at emission so each puff keeps travelling as the next starts.
    vertex SmokeVertex smoke_vertex(uint vid [[vertex_id]], uint instance [[instance_id]],
            constant SmokeSource* sources [[buffer(0)]], constant Frame& f [[buffer(1)]]) {
        SmokeSource source = sources[instance];
        constexpr float2 corners[] = {float2(-1,-1),float2(1,-1),float2(-1,1),
                                      float2(-1,1),float2(1,-1),float2(1,1)};
        float2 uv = corners[vid % 6];
        uint particle = vid / 6;
        bool breath = particle >= 32;
        float time = f.sun.w;
        float wind = saturate(source.rear.w / 11.0);
        constexpr float lifetime = 1.2;
        float age = fract(time/lifetime + float(particle % 32)/32.0);
        float emitted = time - age*lifetime;
        float pulse = fract(emitted / 4.0);
        float exhale = smoothstep(0.23,0.31,pulse) * (1.0-smoothstep(0.44,0.56,pulse));
        float3 center = breath ? source.mouth.xyz : source.tip.xyz;
        float spread = 1.0 - pow(1.0-age, 6.0);
        float lateral = (breath ? 0.165 : 0.078)*spread + 0.054*age*sin(emitted*8.0);
        float back = wind * (0.32*age + 0.68*age*age) + 0.045*age*sin(emitted*13.0);
        if (breath) back -= 0.127*spread;
        center += source.side.xyz*lateral + source.rear.xyz*back;
        float lift = age*(0.32 - 0.13*wind + 0.036*cos(emitted*11.0));
        center.y += breath ? lift*age : lift;
        float radius = breath ? 0.012 + age*0.12 : 0.006 + age*0.054;
        float opacity = (breath ? 0.18*exhale : 0.28) * (1.0-smoothstep(0.16,1.0,age));
        opacity *= smoothstep(0.0,0.032,age);
        center += radius*(normalize(f.across.xyz)*uv.x + normalize(f.above.xyz)*uv.y);
        return {f.projection * float4(center,1), uv, opacity};
    }

    fragment half4 smoke_fragment(SmokeVertex v [[stage_in]]) {
        float density = saturate(1.0-dot(v.uv,v.uv));
        return half4(0.84h,0.87h,0.90h,half(density*density*v.opacity));
    }

    fragment half4 ghost_fragment(SceneVertex v [[stage_in]], constant Frame& f [[buffer(1)]]) {
        float3 view = f.eye.xyz - v.world;
        float3 n = normalize(v.normal);
        float diffuse = dot(n,f.sun.xyz);
        float band = diffuse > 0.5 ? 1.0 : (diffuse > -0.22 ? 0.76 : 0.51);
        float pigment = dot(float3(v.color),float3(0.33,0.51,0.16));
        float highlight = 1.0 - smoothstep(0.10,0.37,abs(dot(n,normalize(view))));
        float3 tint = mix(float3(0.0,0.54,0.74),float3(0.38,1.0,1.0),saturate(pigment*1.35));
        float3 ghost = mix(tint*band, float3(0.70,1.0,1.0), highlight);
        float fade = smoothstep(1.7,3.8,length(view)) * (1.0-smoothstep(86.0,105.0,length(view)));
        return half4(half3(ghost),half((0.65+0.27*highlight)*fade));
    }

    // Quantized lighting stays legible at riding distance. In close shots,
    // reflected key and rim panels reveal the material under the pigment.
    float3 riderSurface(SceneVertex v, float3 pigment, float3 n, float3 eye,
                        float3 sun, float lit, float3 diffuse) {
        float facing = saturate(abs(dot(n,eye)));
        float daylight = dot(n,sun);
        float3 refl = reflect(-eye,n);
        float rim = (1.0-smoothstep(0.08,0.42,facing)) * smoothstep(-0.45,0.65,n.y);
        float sheen = saturate(dot(refl,sun));
        float3 ice = float3(0.72,0.89,1.0);
        float3 white = float3(1.0,0.97,0.90);
        float key = smoothstep(0.58,0.65,refl.y) - smoothstep(0.86,0.90,refl.y);
        float3 c = diffuse;
        float ink = 0.58;
        if ((v.material & 64u) != 0) {
            // A broad warm shadow with cool grazing light. The face has
            // a softer specular response than exposed arms and legs.
            float wrap = saturate((daylight+0.52)*0.66);
            float edge = (1.0-facing)*(1.0-facing);
            if (v.joint == 15) {
                float tone = 0.735 + 0.31*wrap + 0.06*smoothstep(0.05,0.68,daylight);
                lit *= 0.5 + 0.5*smoothstep(-0.2,0.25,daylight);
                float3 ambient = mix(float3(0.96,0.73,0.70),float3(0.89,0.87,0.96),0.5+0.5*n.y);
                c = pigment * tone * mix(ambient,white,lit);
                c += pigment*float3(0.13,0.057,0.025)*edge;
                c += white*(0.075*pow(sheen,12.0)*lit) + ice*rim*0.12;
                ink = 0.20;
            } else {
                float tone = 0.61 + 0.34*wrap + 0.14*smoothstep(-0.16,0.45,daylight);
                // Sky fill picks out the planes between muscle heads on
                // the shaded side of the rider, especially at the calf.
                tone += 0.065*n.y;
                float3 ambient = mix(float3(0.85,0.63,0.57),float3(0.91,0.84,0.89),0.5+0.5*n.y);
                c = pigment * tone * mix(ambient,white,lit);
                c += pigment*float3(0.085,0.043,0.025)*edge;
                c += white*(0.067*pow(sheen,8.0)*lit) + ice*rim*0.115;
                c += ice*0.032*smoothstep(0.35,0.96,refl.y);
                ink = 0.25;
            }
        } else if ((v.material & 3u) != 0) {
            // A broad sheen carries the shape of the thighs and shoulder
            // blades through the fabric, even in very dark team colours.
            float light = smoothstep(-0.45,0.82,daylight);
            float3 cloth = pigment*(0.68+0.38*light)*mix(float3(0.65,0.73,0.87),white,lit);
            c = mix(c,cloth,0.73) + ice*(0.019+0.032*light)*lit;
            c += ice*rim*0.12 + white*(0.065*pow(sheen,7.0)*lit);
            ink = 0.41;
        } else if ((v.material & 32u) != 0) {
            // A curved sports lens reflects a sky gradient, the shaded
            // road and a pair of tall softboxes sweeping past the temple.
            float horizon = smoothstep(-0.10,0.02,refl.y);
            float strip = 1.0-smoothstep(0.008,0.032,abs(refl.y+0.04+0.085*refl.x));
            float panel = abs(refl.x+0.21*refl.y+0.37);
            float bars = 1.0-smoothstep(0.055,0.075,panel)
                       + 0.65*(1.0-smoothstep(0.008,0.019,abs(panel-0.11)));
            float sky = smoothstep(-0.11,0.26,refl.y);
            c = pigment*(0.45+0.49*horizon) + ice*(0.035+0.13*sky+0.35*strip);
            c += ice*(0.45*bars*sky+0.17*key) + white*0.52*smoothstep(0.95,0.995,sheen);
            c = mix(c,ice,0.40*pow(1.0-facing,3.0));
            ink = 0.22;
        } else if ((v.material & 16u) != 0 || (v.joint >= 27 && v.joint <= 35)) {
            float metal = 0.36 + 0.52*smoothstep(-0.24,0.01,refl.y)
                               - 0.21*smoothstep(0.18,0.27,refl.y) + 0.45*key;
            float stripe = 1.0-smoothstep(0.035,0.12,abs(refl.x-0.45));
            c = mix(c, pigment*metal,0.68);
            c += ice*(0.16*stripe+0.10*key+0.23*rim) + white*0.44*smoothstep(0.87,0.95,sheen);
            c *= 0.71+0.29*lit;
            ink = 0.30;
        } else if (v.joint == 4 || v.joint == 6 || v.joint == 7 || v.joint == 8 || (v.material & 128u) != 0) {
            bool carbon = v.joint == 6 || v.joint == 7;
            float lacquer = carbon ? 0.36 : 1.0;
            float panel = 1.0-smoothstep(0.018,0.085,abs(refl.y-0.54+0.10*refl.x));
            float3 glint = ice*(0.105*key+0.17*panel) + white*0.34*smoothstep(0.91,0.975,sheen);
            // A narrow skylight follows the curvature of enameled tubes
            // even as they turn away from the specular highlight.
            float edge = (1.0-facing)*(1.0-facing);
            float sky = smoothstep(-0.14,0.5,refl.y);
            c += (glint*lacquer + ice*rim*0.14)*(0.48+0.52*lit);
            c = mix(c,ice,edge*(0.055+sky*0.18)*lacquer);
            ink = 0.49;
        } else {
            // Diffuse fabric and matte rubber. Keep the rim light broad to
            // distinguish a dark bib against the dark side of the saddle.
            c += (0.023+0.032*smoothstep(0.12,0.75,daylight))*ice*lit;
            c += ice*rim*0.115 + white*0.028*smoothstep(0.72,0.84,sheen);
        }
        return mix(c,float3(0.048,0.063,0.105),ink*(1.0-smoothstep(0.027,0.155,facing)));
    }

    fragment half4 scene_fragment(SceneVertex v [[stage_in]], constant Frame& f [[buffer(1)]],
                                  depth2d<float> shadow [[texture(0)]], depth2d<float> bike [[texture(1)]]) {
        float3 view = f.eye.xyz - v.world;
        float distance = length(view);
        float3 n = normalize(v.normal);
        float3 albedo = float3(v.color);
        if (v.joint == 36 && v.material == 160u) {
            float draw = saturate(cos((f.sun.w-0.42)*1.5707963));
            return half4(half3(mix(float3(0.76,0.16,0.04),float3(1,0.67,0.19),draw*draw)),1);
        }
        if (v.joint >= 4 && v.material == 144u) return half4(half3(albedo),1);
        float lambert = dot(n,f.sun.xyz);
        if (v.joint == 3) return half4(half3(ocean(v.world,distance,f)),1);
        if (v.joint == 2) {
            float3 cloud = mix(float3(0.79,0.89,0.97),float3(1.0,1.0,0.96),smoothstep(-0.74,0.24,lambert));
            return half4(half3(mix(cloud, f.horizon.rgb*0.52, max(f.horizon.w,f.zenith.w))),1);
        }
        if (v.joint == 1) {
            float shade = lambert < -0.3 ? 0.72 : (lambert < 0.24 ? 0.84 : 1.04);
            float3 rock = albedo*shade;
            if (f.uhd != 0) rock = albedo * daylight(n,lambert,1.0,f);
            float mist = saturate(0.26+distance*0.00027 + view.y*0.00090);
            rock *= 1.0 - f.horizon.w * 0.58;
            return half4(half3(mix(rock,mix(f.horizon.rgb,f.zenith.rgb,0.28),mist)),1);
        }

        // Quantised diffuse bands, cool shadow fill and an ink edge on the rider.
        float3 light = lambert > 0.61 ? float3(1.06,1.04,0.99)
                     : lambert > 0.12 ? float3(0.98,0.96,0.93)
                     : lambert > -0.42 ? float3(0.82,0.86,0.91)
                     : float3(0.59,0.70,0.82);
        // A flipped bias draws a hard shadow line across curved skin.
        bool skin = v.joint >= 4 && (v.material & 64u) != 0;
        float3 nLight = skin ? n : n*sign(lambert);
        float lit = 1.0;
        if (f.eye.w != 0 && distance < 82.0) {
            float4 receiver = f.light*float4(v.world+nLight*0.05,1);
            lit = f.uhd != 0 ? softSunlight(receiver,shadow,0.00024,3.2) : sunlight(receiver,shadow,0.00024);
        }
        float overcast = f.atmosphere.x*0.68;
        lit = mix(lit,0.87,overcast);
        light = mix(light,float3(0.86,0.90,0.96),overcast);
        // World-space grain gives a cue to speed without a texture fetch.
        // Fade fine detail before the view foreshortens it into shimmer.
        float wet = 0.0;
        if (v.joint == 0 && f.eye.w != 0) {
            albedo *= 1.0 - f.atmosphere.z*0.14;
            if (n.y > 0.80 && distance < 65.0 && v.material == 0) {
                float2 p = v.world.xz;
                float patch = cloudLayer(p*0.48);
                float detail = 1.0-smoothstep(0.008,0.035,max(fwidth(p.x),fwidth(p.y)));
                float2 skew = float2(p.x+0.65*p.y,p.y-0.65*p.x);
                float grain = (cloudLayer(skew*26.0)-0.5)*detail;
                float fade = 1.0-smoothstep(26.0,65.0,distance);
                albedo *= 1.0 + ((patch-0.5)*0.063 + grain*0.048)*fade;
                wet = f.atmosphere.z*fade*smoothstep(0.32,0.73,patch);
            }
        }
        float3 local = (f.bike * float4(v.world,1)).xyz;
        if (dot(local,local) < (f.uhd != 0 ? 121.0 : 10.0)) {
            float4 samplePoint = f.bikeLight*float4(v.world+nLight*0.0045,1);
            float riderLight = f.uhd != 0 ? softSunlight(samplePoint,bike,0.00019,v.joint == 0 ? 5.0 : 2.4)
                                          : sunlight(samplePoint,bike,0.00054);
            if (f.eye.w == 0 && skin) {
                // In the studio each shadow texel spans several pixels on
                // the skin. Soften shadows from the brim and bent limbs.
                float4 dx = float4(0.0016,0.0008,0,0);
                float4 dy = float4(-dx.y,dx.x,0,0);
                riderLight += sunlight(samplePoint+dx,bike,0.00054) + sunlight(samplePoint-dx,bike,0.00054);
                riderLight += sunlight(samplePoint+dy,bike,0.00054) + sunlight(samplePoint-dy,bike,0.00054);
                riderLight *= 0.2;
            }
            float ambient = f.eye.w == 0 ? 0.45 : overcast*0.78;
            lit = min(lit, mix(ambient,1.0,riderLight));
            if (v.joint == 0) {
                float2 offset = local.xz * float2(3.2,0.93);
                // Concentrate occlusion at the tire patches. The ground
                // moves away from the bike on bridges and steep slopes.
                float2 patch = float2(local.x*14.0,(abs(local.z)-0.50)*6.8);
                float occlusion = 0.22*exp(-dot(offset,offset)*1.8) + 0.45*exp(-dot(patch,patch));
                albedo *= 1.0 - occlusion*(1.0-smoothstep(0.06,0.32,abs(local.y)));
            }
        }
        float bounce = smoothstep(0.06,0.65,-lambert)*0.33;
        float3 color = albedo*light*mix(float3(0.61,0.70,0.83),float3(1),max(bounce,lit));
        if (f.uhd != 0) color = albedo * daylight(n,lambert,lit,f);
        if (wet > 0) {
            float angle = 1.0-saturate(dot(n,view/max(0.001,distance)));
            color = mix(color,f.horizon.rgb,wet*angle*angle*(0.14+0.25*lit));
            if (f.uhd != 0) {
                float3 reflected = reflect(-view/max(0.001,distance),n);
                float shine = pow(saturate(dot(reflected,f.sun.xyz)),42.0);
                color += float3(0.52,0.43,0.31)*shine*wet*lit*(1.0-f.atmosphere.x);
            }
        }
        if (v.joint > 3) {
            color = riderSurface(v,albedo,n,view/max(0.001,distance),f.sun.xyz,lit,color);
        }
        if (f.eye.w != 0) {
            float neon = smoothstep(0.60,0.95,max(max(albedo.r,albedo.g),albedo.b));
            float glow = f.horizon.w * neon;
            float night = (v.joint > 3 ? 0.22 : 0.53) * f.horizon.w;
            color *= mix(float3(1),float3(1.13,0.85,0.79),f.zenith.w);
            color *= 1.0 - night;
            color += albedo*glow*0.55;
            if (f.uhd != 0 && v.joint == 0 && f.horizon.w > 0.0 && n.y > 0.6 && local.z < -0.6) {
                // A handlebar beam follows the rider's heading. Broaden the
                // pool across the road and roll off before the next bend.
                float ahead = -local.z;
                float spread = local.x / (0.42 + 0.22*ahead);
                float beam = exp(-spread*spread) * smoothstep(0.6,3.8,ahead)
                           * (1.0-smoothstep(5.0,22.0,ahead)) * (1.0-smoothstep(0.3,1.8,abs(local.y)));
                color += (albedo*0.49 + float3(0.05,0.08,0.12)) * (beam*f.horizon.w*f.horizon.w);
            }
        }
        if (v.joint == 0 && n.y > 0.48) color += underglowAt(local,f);
        // Street windows share the sky palette. Grazing angles see more
        // reflected light, upper stories clear the opposite roof line and
        // a subset of the panes switch to warm interiors after dark.
        if (v.joint == 0 && (v.material == 2 || v.material == 6 || v.material == 4)) {
            float3 ray = -view/max(0.001,distance);
            float3 reflection = reflect(ray,n);
            float sky = smoothstep(0.04,0.40,reflection.y);
            float fresnel = 1.0-saturate(abs(dot(ray,n)));
            float3 tint = mix(f.horizon.rgb,f.zenith.rgb,saturate(0.20+0.74*reflection.y));
            float3 glass = mix(float3(0.12,0.18,0.27)*(1.0-f.horizon.w*0.68),tint,
                               0.06+0.46*sky+0.24*fresnel*fresnel);
            float on = v.material == 2 ? 1.0 : 0.0;
            float pane = 1.0;
            if (v.material == 4) {
                float2 cell = float2(dot(v.world.xz,float2(n.z,-n.x))/3.2,v.world.y/3.3);
                float2 delta = abs(fract(cell)-0.5);
                float width = clamp(max(fwidth(cell.x),fwidth(cell.y)),0.055,0.25);
                pane = 1.0-smoothstep(0.27-width,0.27+width,max(delta.x,delta.y));
                on = step(0.6,hashCell(floor(cell)));
            } else {
                glass = mix(color,glass,0.57+0.19*fresnel);
            }
            glass = mix(glass,float3(1.0,0.78,0.41),on*f.atmosphere.y*0.90);
            color = mix(color,glass,pane);
        } else if (v.material == 8) {
            float3 lake = ocean(v.world,distance,f)*float3(0.74,0.81,0.91);
            color = mix(color,lake*(1.0-f.atmosphere.y*0.64),0.66);
        }
        if (distance > 12.0) {
            // First separate successive blocks with a thin blue veil,
            // then merge distant silhouettes into the horizon. Rain and
            // low cloud shorten visibility without whitening the foreground.
            float depth = (distance-12.0)*(1.0+f.atmosphere.z*0.87+f.atmosphere.x*0.16);
            float fog = smoothstep(0.0,473.0,depth);
            float veil = 0.19*smoothstep(0.0,118.0,depth);
            float3 haze = mix(f.horizon.rgb,f.zenith.rgb,0.32-fog*0.12);
            color = mix(color,haze,mix(veil,1.0,fog));
        }
        return half4(half3(color),1);
    }
    """
}
