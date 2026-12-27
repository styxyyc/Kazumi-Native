// Use the TypeScript compiler bundled with Hvigor to exercise the actual non-UI ArkTS files.
const ts = require(process.env.KAZUMI_TYPESCRIPT || 'typescript')
const fs = require('node:fs')
const path = require('node:path')
const root = path.resolve(__dirname, '../entry/src/main/ets')
const mocks = new Map()
require.extensions['.ets'] = function (mod, file) {
  const result = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
    fileName: file.replace(/\.ets$/, '.ts'), reportDiagnostics: true
  })
  if (result.diagnostics.length) throw Error(ts.formatDiagnostics(result.diagnostics, ts.sys))
  const real = mod.require.bind(mod)
  mod.require = name => mocks.has(name) ? mocks.get(name) : real(name)
  mod._compile(result.outputText, file)
}
module.exports = { load: name => require(path.join(root, name + '.ets')), mocks }
