import { createHash } from 'node:crypto';
import { existsSync, writeFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { platform, arch } from 'node:os';
import { join, resolve } from 'node:path';

const wtPath = resolve(process.env.ORCA_WORKTREE_PATH || process.cwd());
const hash = createHash('sha256').update(wtPath.toLowerCase()).digest();
const offset = hash.readUInt16BE(0) % 500;

writeFileSync(
  join(wtPath, '.env.worktree'),
  [
    `PORT=${3000 + offset}`,
    `API_PORT=${8000 + offset}`,
    `WORKER_PORT=${9000 + offset}`,
    `HOST_OS=${platform()}`,
    `HOST_ARCH=${arch()}`,
  ].join('\n') + '\n',
  'utf8',
);

if (!existsSync(join(wtPath, '.env'))) {
  console.log('[orca-setup] 无 .env（如本机需要开发期签名/配置再写入 .worktreeinclude，生产私钥留外部）');
}

const probes = [
  ['swift', ['--version']],
  ['cargo', ['--version']],
  ['sccache', ['--version']],
  ...(platform() === 'darwin' ? [['xcodebuild', ['-version']]] : []),
];

const available = probes
  .filter(([cmd, args]) => {
    const res = spawnSync(cmd, args, {
      stdio: 'ignore',
      shell: platform() === 'win32',
    });
    return res.status === 0;
  })
  .map(([cmd]) => cmd);

console.log(`[orca-setup] awake ready (${platform()}/${arch()}), ports +${offset}`);
console.log(`[orca-setup] toolchains: ${available.join(', ') || 'none detected'}`);
console.log('[orca-setup] App 线遵循「逻辑并行、编译串行」：独立 .build/、rust/target/ 与 DerivedData（禁止共享）。');
