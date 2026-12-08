#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// 通话里的头像张嘴：嘴下面那一块（下唇到下巴）往下拉一点，越靠嘴中间拉得越多。
// mouth：嘴的中心（点）；size：x 是嘴的半宽，y 是嘴到下巴的距离；open：0 到 1
[[ stitchable ]] float2 jaw(float2 p, float2 mouth, float2 size, float open) {
    float2 d = (p - mouth) / max(size, float2(1.0));
    if (d.y < -0.25 || d.y > 1.4 || fabs(d.x) > 2.2) return p;
    float across = exp(-(d.x * d.x) * 1.6);                           // 横着离嘴中间越远拉得越少
    float down = smoothstep(-0.25, 0.05, d.y) * (1.0 - smoothstep(0.7, 1.4, d.y));      // 嘴线以下、下巴以上
    return p - float2(0.0, open * size.y * 0.22 * across * down);     // 从上面取像素：下巴就往下走了
}
