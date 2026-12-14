// Where the tests look for libh3 (v4): Homebrew on the Mac (Apple silicon, Intel), the distro package on Linux
// (`apt install libh3-1`). Paths are absolute: the FFI loader resolves a bare name against the working directory.
const h3LibPaths = [
  '/opt/homebrew/lib/libh3.dylib',
  '/usr/local/lib/libh3.dylib',
  '/usr/lib/x86_64-linux-gnu/libh3.so.1',
  '/usr/lib/aarch64-linux-gnu/libh3.so.1',
  '/usr/local/lib/libh3.so',
];
