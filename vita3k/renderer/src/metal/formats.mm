// Vita3K emulator project
// Copyright (C) 2026 Vita3K team
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License along
// with this program; if not, write to the Free Software Foundation, Inc.,
// 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.

#include "metal_impl.h"

namespace renderer::metal {

using F = vk::Format;

MTLPixelFormat to_pixel_format(vk::Format format) {
    switch (format) {
    case F::eR8G8B8A8Unorm: return MTLPixelFormatRGBA8Unorm;
    case F::eR8G8B8A8Srgb: return MTLPixelFormatRGBA8Unorm_sRGB;
    case F::eR8G8B8A8Snorm: return MTLPixelFormatRGBA8Snorm;
    case F::eR8G8B8A8Uint: return MTLPixelFormatRGBA8Uint;
    case F::eR8G8B8A8Sint: return MTLPixelFormatRGBA8Sint;
    case F::eB8G8R8A8Unorm: return MTLPixelFormatBGRA8Unorm;
    case F::eR8Unorm: return MTLPixelFormatR8Unorm;
    case F::eR8Srgb: return MTLPixelFormatR8Unorm_sRGB;
    case F::eR8Snorm: return MTLPixelFormatR8Snorm;
    case F::eR8Uint: return MTLPixelFormatR8Uint;
    case F::eR8Sint: return MTLPixelFormatR8Sint;
    case F::eR8G8Unorm: return MTLPixelFormatRG8Unorm;
    case F::eR8G8Srgb: return MTLPixelFormatRG8Unorm_sRGB;
    case F::eR8G8Snorm: return MTLPixelFormatRG8Snorm;
    case F::eR8G8Uint: return MTLPixelFormatRG8Uint;
    case F::eR8G8Sint: return MTLPixelFormatRG8Sint;
    case F::eR16Unorm: return MTLPixelFormatR16Unorm;
    case F::eR16Snorm: return MTLPixelFormatR16Snorm;
    case F::eR16Sfloat: return MTLPixelFormatR16Float;
    case F::eR16Uint: return MTLPixelFormatR16Uint;
    case F::eR16Sint: return MTLPixelFormatR16Sint;
    case F::eR16G16Unorm: return MTLPixelFormatRG16Unorm;
    case F::eR16G16Snorm: return MTLPixelFormatRG16Snorm;
    case F::eR16G16Sfloat: return MTLPixelFormatRG16Float;
    case F::eR16G16Uint: return MTLPixelFormatRG16Uint;
    case F::eR16G16Sint: return MTLPixelFormatRG16Sint;
    case F::eR16G16B16A16Unorm: return MTLPixelFormatRGBA16Unorm;
    case F::eR16G16B16A16Snorm: return MTLPixelFormatRGBA16Snorm;
    case F::eR16G16B16A16Sfloat: return MTLPixelFormatRGBA16Float;
    case F::eR16G16B16A16Uint: return MTLPixelFormatRGBA16Uint;
    case F::eR16G16B16A16Sint: return MTLPixelFormatRGBA16Sint;
    case F::eR32Sfloat: return MTLPixelFormatR32Float;
    case F::eR32Uint: return MTLPixelFormatR32Uint;
    case F::eR32Sint: return MTLPixelFormatR32Sint;
    case F::eR32G32Sfloat: return MTLPixelFormatRG32Float;
    case F::eR32G32Uint: return MTLPixelFormatRG32Uint;
    case F::eR32G32Sint: return MTLPixelFormatRG32Sint;
    case F::eR32G32B32A32Sfloat: return MTLPixelFormatRGBA32Float;
    case F::eR32G32B32A32Uint: return MTLPixelFormatRGBA32Uint;
    case F::eR32G32B32A32Sint: return MTLPixelFormatRGBA32Sint;
    // packed formats: MoltenVK's matches (same bytes in memory)
    case F::eR5G6B5UnormPack16: return MTLPixelFormatB5G6R5Unorm;
    case F::eR4G4B4A4UnormPack16: return MTLPixelFormatABGR4Unorm;
    case F::eA1R5G5B5UnormPack16: return MTLPixelFormatBGR5A1Unorm;
    case F::eR5G5B5A1UnormPack16: return MTLPixelFormatA1BGR5Unorm;
    case F::eA2R10G10B10UnormPack32: return MTLPixelFormatBGR10A2Unorm;
    case F::eA2B10G10R10UnormPack32: return MTLPixelFormatRGB10A2Unorm;
    case F::eB10G11R11UfloatPack32: return MTLPixelFormatRG11B10Float;
    case F::eE5B9G9R9UfloatPack32: return MTLPixelFormatRGB9E5Float;
    // compressed
    case F::eEtc2R8G8B8UnormBlock: return MTLPixelFormatETC2_RGB8;
    case F::eEtc2R8G8B8SrgbBlock: return MTLPixelFormatETC2_RGB8_sRGB;
    case F::eEtc2R8G8B8A8UnormBlock: return MTLPixelFormatEAC_RGBA8;
    case F::ePvrtc14BppUnormBlockIMG: return MTLPixelFormatPVRTC_RGBA_4BPP;
    case F::ePvrtc12BppUnormBlockIMG: return MTLPixelFormatPVRTC_RGBA_2BPP;
    case F::ePvrtc14BppSrgbBlockIMG: return MTLPixelFormatPVRTC_RGBA_4BPP_sRGB;
    case F::ePvrtc12BppSrgbBlockIMG: return MTLPixelFormatPVRTC_RGBA_2BPP_sRGB;
    case F::eBc1RgbaUnormBlock: return MTLPixelFormatBC1_RGBA;
    case F::eBc1RgbaSrgbBlock: return MTLPixelFormatBC1_RGBA_sRGB;
    case F::eBc2UnormBlock: return MTLPixelFormatBC2_RGBA;
    case F::eBc2SrgbBlock: return MTLPixelFormatBC2_RGBA_sRGB;
    case F::eBc3UnormBlock: return MTLPixelFormatBC3_RGBA;
    case F::eBc3SrgbBlock: return MTLPixelFormatBC3_RGBA_sRGB;
    case F::eBc4UnormBlock: return MTLPixelFormatBC4_RUnorm;
    case F::eBc4SnormBlock: return MTLPixelFormatBC4_RSnorm;
    case F::eBc5UnormBlock: return MTLPixelFormatBC5_RGUnorm;
    case F::eBc5SnormBlock: return MTLPixelFormatBC5_RGSnorm;
    case F::eBc6HUfloatBlock: return MTLPixelFormatBC6H_RGBUfloat;
    case F::eBc6HSfloatBlock: return MTLPixelFormatBC6H_RGBFloat;
    case F::eBc7UnormBlock: return MTLPixelFormatBC7_RGBAUnorm;
    case F::eBc7SrgbBlock: return MTLPixelFormatBC7_RGBAUnorm_sRGB;
    case F::eAstc4x4UnormBlock: return MTLPixelFormatASTC_4x4_LDR;
    case F::eAstc4x4SrgbBlock: return MTLPixelFormatASTC_4x4_sRGB;
    case F::eAstc5x4UnormBlock: return MTLPixelFormatASTC_5x4_LDR;
    case F::eAstc5x4SrgbBlock: return MTLPixelFormatASTC_5x4_sRGB;
    case F::eAstc5x5UnormBlock: return MTLPixelFormatASTC_5x5_LDR;
    case F::eAstc5x5SrgbBlock: return MTLPixelFormatASTC_5x5_sRGB;
    case F::eAstc6x5UnormBlock: return MTLPixelFormatASTC_6x5_LDR;
    case F::eAstc6x5SrgbBlock: return MTLPixelFormatASTC_6x5_sRGB;
    case F::eAstc6x6UnormBlock: return MTLPixelFormatASTC_6x6_LDR;
    case F::eAstc6x6SrgbBlock: return MTLPixelFormatASTC_6x6_sRGB;
    case F::eAstc8x5UnormBlock: return MTLPixelFormatASTC_8x5_LDR;
    case F::eAstc8x5SrgbBlock: return MTLPixelFormatASTC_8x5_sRGB;
    case F::eAstc8x6UnormBlock: return MTLPixelFormatASTC_8x6_LDR;
    case F::eAstc8x6SrgbBlock: return MTLPixelFormatASTC_8x6_sRGB;
    case F::eAstc8x8UnormBlock: return MTLPixelFormatASTC_8x8_LDR;
    case F::eAstc8x8SrgbBlock: return MTLPixelFormatASTC_8x8_sRGB;
    case F::eAstc10x5UnormBlock: return MTLPixelFormatASTC_10x5_LDR;
    case F::eAstc10x5SrgbBlock: return MTLPixelFormatASTC_10x5_sRGB;
    case F::eAstc10x6UnormBlock: return MTLPixelFormatASTC_10x6_LDR;
    case F::eAstc10x6SrgbBlock: return MTLPixelFormatASTC_10x6_sRGB;
    case F::eAstc10x8UnormBlock: return MTLPixelFormatASTC_10x8_LDR;
    case F::eAstc10x8SrgbBlock: return MTLPixelFormatASTC_10x8_sRGB;
    case F::eAstc10x10UnormBlock: return MTLPixelFormatASTC_10x10_LDR;
    case F::eAstc10x10SrgbBlock: return MTLPixelFormatASTC_10x10_sRGB;
    case F::eAstc12x10UnormBlock: return MTLPixelFormatASTC_12x10_LDR;
    case F::eAstc12x10SrgbBlock: return MTLPixelFormatASTC_12x10_sRGB;
    case F::eAstc12x12UnormBlock: return MTLPixelFormatASTC_12x12_LDR;
    case F::eAstc12x12SrgbBlock: return MTLPixelFormatASTC_12x12_sRGB;
    // depth / stencil (Apple GPUs have no 24-bit depth)
    case F::eD16Unorm: return MTLPixelFormatDepth16Unorm;
    case F::eD32Sfloat: return MTLPixelFormatDepth32Float;
    case F::eD24UnormS8Uint:
    case F::eD32SfloatS8Uint:
    case F::eX8D24UnormPack32: return MTLPixelFormatDepth32Float_Stencil8;
    case F::eS8Uint: return MTLPixelFormatStencil8;
    default: return MTLPixelFormatInvalid;
    }
}

MTLVertexFormat to_vertex_format(vk::Format format) {
    switch (format) {
    case F::eR8Unorm: return MTLVertexFormatUCharNormalized;
    case F::eR8Snorm: return MTLVertexFormatCharNormalized;
    case F::eR8Uint: return MTLVertexFormatUChar;
    case F::eR8Sint: return MTLVertexFormatChar;
    case F::eR8G8Unorm: return MTLVertexFormatUChar2Normalized;
    case F::eR8G8Snorm: return MTLVertexFormatChar2Normalized;
    case F::eR8G8Uint: return MTLVertexFormatUChar2;
    case F::eR8G8Sint: return MTLVertexFormatChar2;
    case F::eR8G8B8Unorm: return MTLVertexFormatUChar3Normalized;
    case F::eR8G8B8Snorm: return MTLVertexFormatChar3Normalized;
    case F::eR8G8B8Uint: return MTLVertexFormatUChar3;
    case F::eR8G8B8Sint: return MTLVertexFormatChar3;
    case F::eR8G8B8A8Unorm: return MTLVertexFormatUChar4Normalized;
    case F::eR8G8B8A8Snorm: return MTLVertexFormatChar4Normalized;
    case F::eR8G8B8A8Uint: return MTLVertexFormatUChar4;
    case F::eR8G8B8A8Sint: return MTLVertexFormatChar4;
    case F::eR16Unorm: return MTLVertexFormatUShortNormalized;
    case F::eR16Snorm: return MTLVertexFormatShortNormalized;
    case F::eR16Uint: return MTLVertexFormatUShort;
    case F::eR16Sint: return MTLVertexFormatShort;
    case F::eR16Sfloat: return MTLVertexFormatHalf;
    case F::eR16G16Unorm: return MTLVertexFormatUShort2Normalized;
    case F::eR16G16Snorm: return MTLVertexFormatShort2Normalized;
    case F::eR16G16Uint: return MTLVertexFormatUShort2;
    case F::eR16G16Sint: return MTLVertexFormatShort2;
    case F::eR16G16Sfloat: return MTLVertexFormatHalf2;
    case F::eR16G16B16Unorm: return MTLVertexFormatUShort3Normalized;
    case F::eR16G16B16Snorm: return MTLVertexFormatShort3Normalized;
    case F::eR16G16B16Uint: return MTLVertexFormatUShort3;
    case F::eR16G16B16Sint: return MTLVertexFormatShort3;
    case F::eR16G16B16Sfloat: return MTLVertexFormatHalf3;
    case F::eR16G16B16A16Unorm: return MTLVertexFormatUShort4Normalized;
    case F::eR16G16B16A16Snorm: return MTLVertexFormatShort4Normalized;
    case F::eR16G16B16A16Uint: return MTLVertexFormatUShort4;
    case F::eR16G16B16A16Sint: return MTLVertexFormatShort4;
    case F::eR16G16B16A16Sfloat: return MTLVertexFormatHalf4;
    case F::eR32Sfloat: return MTLVertexFormatFloat;
    case F::eR32Uint: return MTLVertexFormatUInt;
    case F::eR32Sint: return MTLVertexFormatInt;
    case F::eR32G32Sfloat: return MTLVertexFormatFloat2;
    case F::eR32G32Uint: return MTLVertexFormatUInt2;
    case F::eR32G32Sint: return MTLVertexFormatInt2;
    case F::eR32G32B32Sfloat: return MTLVertexFormatFloat3;
    case F::eR32G32B32Uint: return MTLVertexFormatUInt3;
    case F::eR32G32B32Sint: return MTLVertexFormatInt3;
    case F::eR32G32B32A32Sfloat: return MTLVertexFormatFloat4;
    case F::eR32G32B32A32Uint: return MTLVertexFormatUInt4;
    case F::eR32G32B32A32Sint: return MTLVertexFormatInt4;
    default: return MTLVertexFormatInvalid;
    }
}

static MTLTextureSwizzle to_swizzle_channel(vk::ComponentSwizzle swizzle, MTLTextureSwizzle identity) {
    switch (swizzle) {
    case vk::ComponentSwizzle::eIdentity: return identity;
    case vk::ComponentSwizzle::eZero: return MTLTextureSwizzleZero;
    case vk::ComponentSwizzle::eOne: return MTLTextureSwizzleOne;
    case vk::ComponentSwizzle::eR: return MTLTextureSwizzleRed;
    case vk::ComponentSwizzle::eG: return MTLTextureSwizzleGreen;
    case vk::ComponentSwizzle::eB: return MTLTextureSwizzleBlue;
    case vk::ComponentSwizzle::eA: return MTLTextureSwizzleAlpha;
    default: return identity;
    }
}

MTLTextureSwizzleChannels to_swizzle(const vk::ComponentMapping &mapping) {
    return MTLTextureSwizzleChannelsMake(
        to_swizzle_channel(mapping.r, MTLTextureSwizzleRed),
        to_swizzle_channel(mapping.g, MTLTextureSwizzleGreen),
        to_swizzle_channel(mapping.b, MTLTextureSwizzleBlue),
        to_swizzle_channel(mapping.a, MTLTextureSwizzleAlpha));
}

vk::ComponentMapping color_to_texture_swizzle(const vk::ComponentMapping &color, const vk::ComponentMapping &texture) {
    // same as vkutil::color_to_texture_swizzle
    const vk::ComponentSwizzle color_parts[4] = { color.r, color.g, color.b, color.a };
    const vk::ComponentSwizzle texture_parts[4] = { texture.r, texture.g, texture.b, texture.a };
    vk::ComponentSwizzle result[4];
    for (int i = 0; i < 4; i++) {
        const vk::ComponentSwizzle component = texture_parts[i];
        if (static_cast<int>(component) < static_cast<int>(vk::ComponentSwizzle::eR)) {
            result[i] = component;
        } else {
            result[i] = vk::ComponentSwizzle::eZero;
            for (int j = 0; j < 4; j++) {
                if (component == color_parts[j])
                    result[i] = static_cast<vk::ComponentSwizzle>(static_cast<int>(vk::ComponentSwizzle::eR) + j);
            }
        }
    }
    return vk::ComponentMapping{ result[0], result[1], result[2], result[3] };
}

bool is_identity(const vk::ComponentMapping &mapping) {
    const auto same = [](vk::ComponentSwizzle swizzle, vk::ComponentSwizzle channel) {
        return swizzle == vk::ComponentSwizzle::eIdentity || swizzle == channel;
    };
    return same(mapping.r, vk::ComponentSwizzle::eR) && same(mapping.g, vk::ComponentSwizzle::eG)
        && same(mapping.b, vk::ComponentSwizzle::eB) && same(mapping.a, vk::ComponentSwizzle::eA);
}

uint32_t bytes_per_texel(MTLPixelFormat format) {
    switch (format) {
    case MTLPixelFormatR8Unorm:
    case MTLPixelFormatR8Unorm_sRGB:
    case MTLPixelFormatR8Snorm:
    case MTLPixelFormatR8Uint:
    case MTLPixelFormatR8Sint:
    case MTLPixelFormatA8Unorm:
    case MTLPixelFormatStencil8:
        return 1;
    case MTLPixelFormatRG8Unorm:
    case MTLPixelFormatRG8Unorm_sRGB:
    case MTLPixelFormatRG8Snorm:
    case MTLPixelFormatRG8Uint:
    case MTLPixelFormatRG8Sint:
    case MTLPixelFormatR16Unorm:
    case MTLPixelFormatR16Snorm:
    case MTLPixelFormatR16Float:
    case MTLPixelFormatR16Uint:
    case MTLPixelFormatR16Sint:
    case MTLPixelFormatB5G6R5Unorm:
    case MTLPixelFormatABGR4Unorm:
    case MTLPixelFormatBGR5A1Unorm:
    case MTLPixelFormatA1BGR5Unorm:
    case MTLPixelFormatDepth16Unorm:
        return 2;
    case MTLPixelFormatRGBA8Unorm:
    case MTLPixelFormatRGBA8Unorm_sRGB:
    case MTLPixelFormatRGBA8Snorm:
    case MTLPixelFormatRGBA8Uint:
    case MTLPixelFormatRGBA8Sint:
    case MTLPixelFormatBGRA8Unorm:
    case MTLPixelFormatBGRA8Unorm_sRGB:
    case MTLPixelFormatRG16Unorm:
    case MTLPixelFormatRG16Snorm:
    case MTLPixelFormatRG16Float:
    case MTLPixelFormatRG16Uint:
    case MTLPixelFormatRG16Sint:
    case MTLPixelFormatR32Float:
    case MTLPixelFormatR32Uint:
    case MTLPixelFormatR32Sint:
    case MTLPixelFormatBGR10A2Unorm:
    case MTLPixelFormatRGB10A2Unorm:
    case MTLPixelFormatRG11B10Float:
    case MTLPixelFormatRGB9E5Float:
    case MTLPixelFormatDepth32Float:
        return 4;
    case MTLPixelFormatRGBA16Unorm:
    case MTLPixelFormatRGBA16Snorm:
    case MTLPixelFormatRGBA16Float:
    case MTLPixelFormatRGBA16Uint:
    case MTLPixelFormatRGBA16Sint:
    case MTLPixelFormatRG32Float:
    case MTLPixelFormatRG32Uint:
    case MTLPixelFormatRG32Sint:
    case MTLPixelFormatDepth32Float_Stencil8:
        return 8;
    case MTLPixelFormatRGBA32Float:
    case MTLPixelFormatRGBA32Uint:
    case MTLPixelFormatRGBA32Sint:
        return 16;
    default:
        return 0;
    }
}

bool is_pvrtc(MTLPixelFormat format) {
    return format == MTLPixelFormatPVRTC_RGBA_2BPP || format == MTLPixelFormatPVRTC_RGBA_4BPP
        || format == MTLPixelFormatPVRTC_RGBA_2BPP_sRGB || format == MTLPixelFormatPVRTC_RGBA_4BPP_sRGB;
}

bool is_compressed(MTLPixelFormat format) {
    return bytes_per_texel(format) == 0 && format != MTLPixelFormatInvalid;
}

MTLPixelFormat to_srgb(MTLPixelFormat format) {
    switch (format) {
    case MTLPixelFormatRGBA8Unorm: return MTLPixelFormatRGBA8Unorm_sRGB;
    case MTLPixelFormatBGRA8Unorm: return MTLPixelFormatBGRA8Unorm_sRGB;
    case MTLPixelFormatR8Unorm: return MTLPixelFormatR8Unorm_sRGB;
    case MTLPixelFormatRG8Unorm: return MTLPixelFormatRG8Unorm_sRGB;
    default: return format;
    }
}

MTLPixelFormat to_linear(MTLPixelFormat format) {
    switch (format) {
    case MTLPixelFormatRGBA8Unorm_sRGB: return MTLPixelFormatRGBA8Unorm;
    case MTLPixelFormatBGRA8Unorm_sRGB: return MTLPixelFormatBGRA8Unorm;
    case MTLPixelFormatR8Unorm_sRGB: return MTLPixelFormatR8Unorm;
    case MTLPixelFormatRG8Unorm_sRGB: return MTLPixelFormatRG8Unorm;
    default: return format;
    }
}

MTLCompareFunction to_compare(vk::CompareOp op) {
    switch (op) {
    case vk::CompareOp::eNever: return MTLCompareFunctionNever;
    case vk::CompareOp::eLess: return MTLCompareFunctionLess;
    case vk::CompareOp::eEqual: return MTLCompareFunctionEqual;
    case vk::CompareOp::eLessOrEqual: return MTLCompareFunctionLessEqual;
    case vk::CompareOp::eGreater: return MTLCompareFunctionGreater;
    case vk::CompareOp::eNotEqual: return MTLCompareFunctionNotEqual;
    case vk::CompareOp::eGreaterOrEqual: return MTLCompareFunctionGreaterEqual;
    default: return MTLCompareFunctionAlways;
    }
}

MTLStencilOperation to_stencil_op(vk::StencilOp op) {
    switch (op) {
    case vk::StencilOp::eKeep: return MTLStencilOperationKeep;
    case vk::StencilOp::eZero: return MTLStencilOperationZero;
    case vk::StencilOp::eReplace: return MTLStencilOperationReplace;
    case vk::StencilOp::eIncrementAndClamp: return MTLStencilOperationIncrementClamp;
    case vk::StencilOp::eDecrementAndClamp: return MTLStencilOperationDecrementClamp;
    case vk::StencilOp::eInvert: return MTLStencilOperationInvert;
    case vk::StencilOp::eIncrementAndWrap: return MTLStencilOperationIncrementWrap;
    case vk::StencilOp::eDecrementAndWrap: return MTLStencilOperationDecrementWrap;
    default: return MTLStencilOperationKeep;
    }
}

MTLBlendFactor to_blend_factor(vk::BlendFactor factor) {
    switch (factor) {
    case vk::BlendFactor::eZero: return MTLBlendFactorZero;
    case vk::BlendFactor::eOne: return MTLBlendFactorOne;
    case vk::BlendFactor::eSrcColor: return MTLBlendFactorSourceColor;
    case vk::BlendFactor::eOneMinusSrcColor: return MTLBlendFactorOneMinusSourceColor;
    case vk::BlendFactor::eDstColor: return MTLBlendFactorDestinationColor;
    case vk::BlendFactor::eOneMinusDstColor: return MTLBlendFactorOneMinusDestinationColor;
    case vk::BlendFactor::eSrcAlpha: return MTLBlendFactorSourceAlpha;
    case vk::BlendFactor::eOneMinusSrcAlpha: return MTLBlendFactorOneMinusSourceAlpha;
    case vk::BlendFactor::eDstAlpha: return MTLBlendFactorDestinationAlpha;
    case vk::BlendFactor::eOneMinusDstAlpha: return MTLBlendFactorOneMinusDestinationAlpha;
    case vk::BlendFactor::eSrcAlphaSaturate: return MTLBlendFactorSourceAlphaSaturated;
    case vk::BlendFactor::eConstantColor: return MTLBlendFactorBlendColor;
    case vk::BlendFactor::eOneMinusConstantColor: return MTLBlendFactorOneMinusBlendColor;
    case vk::BlendFactor::eConstantAlpha: return MTLBlendFactorBlendAlpha;
    case vk::BlendFactor::eOneMinusConstantAlpha: return MTLBlendFactorOneMinusBlendAlpha;
    default: return MTLBlendFactorOne;
    }
}

MTLBlendOperation to_blend_op(vk::BlendOp op) {
    switch (op) {
    case vk::BlendOp::eAdd: return MTLBlendOperationAdd;
    case vk::BlendOp::eSubtract: return MTLBlendOperationSubtract;
    case vk::BlendOp::eReverseSubtract: return MTLBlendOperationReverseSubtract;
    case vk::BlendOp::eMin: return MTLBlendOperationMin;
    case vk::BlendOp::eMax: return MTLBlendOperationMax;
    default: return MTLBlendOperationAdd;
    }
}

MTLSamplerAddressMode to_address_mode(vk::SamplerAddressMode mode) {
    switch (mode) {
    case vk::SamplerAddressMode::eRepeat: return MTLSamplerAddressModeRepeat;
    case vk::SamplerAddressMode::eMirroredRepeat: return MTLSamplerAddressModeMirrorRepeat;
    case vk::SamplerAddressMode::eClampToEdge: return MTLSamplerAddressModeClampToEdge;
    case vk::SamplerAddressMode::eClampToBorder: return MTLSamplerAddressModeClampToBorderColor;
    case vk::SamplerAddressMode::eMirrorClampToEdge: return MTLSamplerAddressModeMirrorClampToEdge;
    default: return MTLSamplerAddressModeRepeat;
    }
}

} // namespace renderer::metal
