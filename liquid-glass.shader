// Liquid Glass Real-Time Background Refraction Shader for OBS Studio (obs-shaderfilter)
// Designed for Gemini Aura 4K OBS Overlay (https://github.com/zhui-zi/obs-overlay)
//
// Apply via: Background Video / Game Capture (or Source Mirror) -> Filters -> User-defined shader
// Check "Load shader text from file" and select this liquid-glass.shader file.

uniform int layout_preset<
	string label = "布局模式 / Layout Preset";
	string widget_type = "select";
	int    option_0_value = 3;
	string option_0_label = "自动完美匹配 Overlay (Auto-Sync)";
	int    option_1_value = 0;
	string option_1_label = "手动：轻量模式顶部胶囊 (Lite Top)";
	int    option_2_value = 1;
	string option_2_label = "手动：全量模式底部栏 (Full Dock)";
	int    option_3_value = 2;
	string option_3_label = "整源裁剪模式 (Whole Source)";
> = 3;

uniform float box_x<
	string label = "自动同步中心 X / Auto Center X (4K px)";
	string widget_type = "slider";
	float minimum = 0.0;
	float maximum = 3840.0;
	float step = 1.0;
> = 1920.0;

uniform float box_y<
	string label = "自动同步中心 Y / Auto Center Y (4K px)";
	string widget_type = "slider";
	float minimum = 0.0;
	float maximum = 2160.0;
	float step = 1.0;
> = 72.0;

uniform float bar_width<
	string label = "胶囊宽度 / Capsule Width (4K px)";
	string widget_type = "slider";
	float minimum = 320.0;
	float maximum = 3840.0;
	float step = 10.0;
> = 2560.0;

uniform float bar_height<
	string label = "胶囊高度 / Capsule Height (4K px)";
	string widget_type = "slider";
	float minimum = 40.0;
	float maximum = 300.0;
	float step = 2.0;
> = 104.0;

uniform float corner_radius<
	string label = "圆角半径 / Corner Radius (4K px)";
	string widget_type = "slider";
	float minimum = 0.0;
	float maximum = 100.0;
	float step = 1.0;
> = 26.0;

uniform float offset_x<
	string label = "水平微调 / Offset X (4K px)";
	string widget_type = "slider";
	float minimum = -1920.0;
	float maximum = 1920.0;
	float step = 2.0;
> = 0.0;

uniform float offset_y<
	string label = "垂直边距微调 / Offset Y (4K px)";
	string widget_type = "slider";
	float minimum = -1080.0;
	float maximum = 1080.0;
	float step = 2.0;
> = 0.0;

uniform float refraction_strength<
	string label = "折射强度 / Refraction Strength (px)";
	string widget_type = "slider";
	float minimum = 0.0;
	float maximum = 160.0;
	float step = 1.0;
> = 58.0;

uniform float bevel_thickness<
	string label = "玻璃曲边宽度 / Lens Bevel Thickness (px)";
	string widget_type = "slider";
	float minimum = 6.0;
	float maximum = 90.0;
	float step = 1.0;
> = 34.0;

uniform float chromatic_dispersion<
	string label = "棱镜色散 / Chromatic Dispersion RGB (px)";
	string widget_type = "slider";
	float minimum = 0.0;
	float maximum = 45.0;
	float step = 0.5;
> = 14.0;

uniform float blur_radius<
	string label = "毛玻璃模糊 / Frosted Blur Radius (px)";
	string widget_type = "slider";
	float minimum = 0.0;
	float maximum = 36.0;
	float step = 0.5;
> = 7.0;

uniform float glass_saturation<
	string label = "玻璃色彩通透度 / Color Vibrancy";
	string widget_type = "slider";
	float minimum = 0.5;
	float maximum = 2.2;
	float step = 0.02;
> = 1.42;

uniform float edge_specular<
	string label = "边缘菲涅尔高光 / Fresnel Edge Glint";
	string widget_type = "slider";
	float minimum = 0.0;
	float maximum = 0.8;
	float step = 0.01;
> = 0.22;

uniform float liquid_ripple<
	string label = "液态微波动 / Subtle Liquid Ripple";
	string widget_type = "slider";
	float minimum = 0.0;
	float maximum = 12.0;
	float step = 0.2;
> = 2.4;

uniform bool mask_only<
	string label = "胶囊外透明 / Transparent Outside (Source Mirror)";
> = false;

float sdRoundedBox(float2 p, float2 halfSize, float radius)
{
	float r = min(radius, min(halfSize.x, halfSize.y));
	float2 q = abs(p) - (halfSize - float2(r, r));
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float2 sdRoundedBoxNormal(float2 p, float2 halfSize, float radius)
{
	float r = min(radius, min(halfSize.x, halfSize.y));
	float2 q = abs(p) - (halfSize - float2(r, r));
	float2 s = float2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);
	if (max(q.x, q.y) > 0.0) {
		float2 mq = max(q, 0.0);
		float len = max(length(mq), 0.0001);
		return (mq / len) * s;
	}
	return (q.x > q.y) ? float2(s.x, 0.0) : float2(0.0, s.y);
}

float3 sampleFrosted(float2 baseUv, float2 blurStepUv)
{
	if (blur_radius <= 0.05) {
		return image.Sample(textureSampler, clamp(baseUv, 0.001, 0.999)).rgb;
	}

	// 13-tap 2-ring disc filter for smooth 60fps frosted glass
	float3 acc = image.Sample(textureSampler, clamp(baseUv, 0.001, 0.999)).rgb * 2.0;
	float wSum = 2.0;

	float2 r1 = blurStepUv * 0.48;
	acc += image.Sample(textureSampler, clamp(baseUv + float2( r1.x,  r1.y), 0.001, 0.999)).rgb * 1.35;
	acc += image.Sample(textureSampler, clamp(baseUv + float2(-r1.x,  r1.y), 0.001, 0.999)).rgb * 1.35;
	acc += image.Sample(textureSampler, clamp(baseUv + float2( r1.x, -r1.y), 0.001, 0.999)).rgb * 1.35;
	acc += image.Sample(textureSampler, clamp(baseUv + float2(-r1.x, -r1.y), 0.001, 0.999)).rgb * 1.35;
	wSum += 5.4;

	float2 r2 = blurStepUv;
	float2 d2 = blurStepUv * 0.70710678;
	acc += image.Sample(textureSampler, clamp(baseUv + float2( r2.x,  0.0),  0.001, 0.999)).rgb;
	acc += image.Sample(textureSampler, clamp(baseUv + float2(-r2.x,  0.0),  0.001, 0.999)).rgb;
	acc += image.Sample(textureSampler, clamp(baseUv + float2( 0.0,  r2.y),  0.001, 0.999)).rgb;
	acc += image.Sample(textureSampler, clamp(baseUv + float2( 0.0, -r2.y),  0.001, 0.999)).rgb;
	acc += image.Sample(textureSampler, clamp(baseUv + float2( d2.x,  d2.y), 0.001, 0.999)).rgb;
	acc += image.Sample(textureSampler, clamp(baseUv + float2(-d2.x,  d2.y), 0.001, 0.999)).rgb;
	acc += image.Sample(textureSampler, clamp(baseUv + float2( d2.x, -d2.y), 0.001, 0.999)).rgb;
	acc += image.Sample(textureSampler, clamp(baseUv + float2(-d2.x, -d2.y), 0.001, 0.999)).rgb;
	wSum += 8.0;

	return acc / wSum;
}

float4 mainImage(VertData v_in) : TARGET
{
	float2 uv = v_in.uv;
	float2 refSize = float2(3840.0, 2160.0);
	float2 boxHalfSize;
	float2 boxCenter;
	float radius = corner_radius;

	if (layout_preset == 3) {
		// Auto-Sync Mode: driven pixel-accurately in real time by obs-ncm-bridge.lua
		boxHalfSize = float2(bar_width * 0.5, bar_height * 0.5);
		boxCenter = float2(box_x + offset_x, box_y + offset_y);
	} else if (layout_preset == 0) {
		// Lightweight Mode: centered top suspended capsule (default top margin 28px)
		boxHalfSize = float2(bar_width * 0.5, bar_height * 0.5);
		boxCenter = float2(1920.0 + offset_x, 28.0 + offset_y + boxHalfSize.y);
	} else if (layout_preset == 1) {
		// Full Stage Mode: bottom-right broadcast dock (default right 50px, bottom 50px)
		boxHalfSize = float2(bar_width * 0.5, bar_height * 0.5);
		boxCenter = float2(3840.0 - 50.0 - boxHalfSize.x + offset_x, 2160.0 - 50.0 - boxHalfSize.y + offset_y);
	} else {
		// Whole Source / Alt-cropped Source Mirror mode
		refSize = max(uv_size, float2(1.0, 1.0));
		boxHalfSize = refSize * 0.5;
		boxCenter = boxHalfSize;
	}

	float2 p = uv * refSize;
	float2 local = p - boxCenter;
	float d = sdRoundedBox(local, boxHalfSize, radius);

	if (d > 1.5) {
		if (mask_only) {
			return float4(0.0, 0.0, 0.0, 0.0);
		}
		return image.Sample(textureSampler, uv);
	}

	float aa = saturate(0.75 - d);
	float distIn = max(0.0, -d);
	float bevel = max(bevel_thickness, 1.0);
	float edgeT = saturate(1.0 - distIn / bevel);

	// Analytical rounded-capsule outward normal
	float2 n = sdRoundedBoxNormal(local, boxHalfSize, radius);

	// Subtle organic liquid glass surface undulation
	float2 ripplePx = float2(
		sin(p.y * 0.042 + elapsed_time * 0.95) * liquid_ripple,
		cos(p.x * 0.016 + elapsed_time * 0.75) * liquid_ripple
	);

	// True spherical-cap Snell refraction: steep optical bending around curved bevel + subtle dome magnification
	float slope = edgeT / sqrt(max(0.10, 1.0 - edgeT * edgeT * 0.88));
	float lensCurve = saturate(slope * 0.36) * (0.45 + 0.55 * edgeT);
	float2 invRef = 1.0 / refSize;
	float2 centerPull = (local / max(boxHalfSize, float2(1.0, 1.0))) * (refraction_strength * 0.16);
	float2 refractUvOffset = (-n * (lensCurve * refraction_strength) - centerPull + ripplePx) * invRef;

	// Strong optical prism dispersion along the curved bevel (R/G/B bend at distinct angles)
	float dispCurve = pow(edgeT, 1.35);
	float2 dispUvOffset = (-n * (dispCurve * chromatic_dispersion)) * invRef;

	float2 uvG = uv + refractUvOffset;
	float2 uvR = uvG + dispUvOffset;
	float2 uvB = uvG - dispUvOffset;

	// Key Liquid Glass secret: keep the curved refraction rim optically crisp while frosting the flat interior
	float rimClarity = 1.0 - 0.76 * pow(edgeT, 1.15);
	float2 blurStepUv = float2(blur_radius, blur_radius) * rimClarity * invRef;

	float3 colG = sampleFrosted(uvG, blurStepUv);
	float3 glassRgb;
	if (chromatic_dispersion > 0.05 && dispCurve > 0.01) {
		float3 colR = sampleFrosted(uvR, blurStepUv * 0.55);
		float3 colB = sampleFrosted(uvB, blurStepUv * 0.55);
		glassRgb = float3(colR.r, colG.g, colB.b);
	} else {
		glassRgb = colG;
	}

	// Multiplicative caustic light focusing along the curved meniscus (amplifies real background colors, zero white haze)
	float causticBand = sin(edgeT * 3.14159265) * pow(edgeT, 0.75);
	float topBias = saturate(0.62 - n.y * 0.38);
	glassRgb = saturate(glassRgb * (1.0 + causticBand * 0.34 * topBias));

	// Optical vibrancy boost (rich refracted colors like thick crystal)
	float luma = dot(glassRgb, float3(0.2126, 0.7152, 0.0722));
	glassRgb = saturate(lerp(float3(luma, luma, luma), glassRgb, glass_saturation));

	// Razor-sharp Fresnel glass rim specular reflection on the outermost curve (no milky wash)
	float fresnel = pow(edgeT, 5.5) * edge_specular * saturate(0.55 - n.y * 0.45);
	float bottomBounce = pow(edgeT, 4.5) * (edge_specular * 0.45) * saturate(0.25 + n.y * 0.75);
	glassRgb = saturate(
		glassRgb
		+ float3(fresnel * 0.95, fresnel * 0.98, fresnel * 1.06)
		+ float3(bottomBounce * 0.72, bottomBounce * 0.88, bottomBounce * 1.12)
	);

	if (mask_only) {
		return float4(glassRgb, aa);
	}

	float4 baseCol = image.Sample(textureSampler, uv);
	return float4(lerp(baseCol.rgb, glassRgb, aa), baseCol.a);
}
