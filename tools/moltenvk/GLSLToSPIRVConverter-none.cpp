/*
 * GLSLToSPIRVConverter-none.cpp: stands in for MoltenVK's GLSLToSPIRVConverter.cpp when MoltenVK
 * is built without glslang (tools/build-moltenvk.sh). It only drops VK_NV_glsl_shader, which
 * Wine never uses: Wine hands MoltenVK SPIR-V (vkd3d-shader's), never GLSL. A GLSL shader
 * module fails to convert with a message saying so.
 *
 * License: Apache-2.0, like MoltenVK.
 */
#include "GLSLToSPIRVConverter.h"
#include "MVKCommonEnvironment.h"

using namespace mvk;

MVK_PUBLIC_SYMBOL void GLSLToSPIRVConverter::setGLSL(const std::string& glslSrc) { _glsls = { glslSrc }; }
MVK_PUBLIC_SYMBOL void GLSLToSPIRVConverter::setGLSL(const char* glslSrc, size_t length) {
	setGLSL(length ? std::string(glslSrc, length) : std::string(glslSrc));
}
MVK_PUBLIC_SYMBOL void GLSLToSPIRVConverter::setGLSLs(const std::vector<std::string>& glslSrcs) { _glsls = glslSrcs; }
MVK_PUBLIC_SYMBOL bool GLSLToSPIRVConverter::convert(MVKGLSLConversionShaderStage, GLSLToSPIRVConversionResult& conversionResult, bool, bool) {
	conversionResult.spirv.clear();
	conversionResult.resultLog = "GLSL shaders aren't supported: this MoltenVK was built without glslang.\n";
	return false;
}
