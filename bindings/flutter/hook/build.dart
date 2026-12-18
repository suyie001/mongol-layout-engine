import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }

    final packageRoot = Directory.fromUri(input.packageRoot);
    final rustDir = _resolveRustDir(packageRoot);
    final manifestPath = File.fromUri(rustDir.uri.resolve('Cargo.toml')).path;

    // Register incremental file dependencies so Rust edits automatically re-trigger this hook.
    _addRustDependencies(rustDir, output);

    final codeConfig = input.config.code;
    final targetOS = codeConfig.targetOS;
    final targetArch = codeConfig.targetArchitecture;

    final isHostBuild =
        targetOS == OS.current && targetArch == Architecture.current;
    final rustTarget = isHostBuild
        ? null
        : _rustTargetTriple(
            targetOS: targetOS,
            targetArch: targetArch,
            iosSdk: targetOS == OS.iOS ? codeConfig.iOS.targetSdk : null,
          );

    final cargoExe = _findCargoExecutable();
    final cargoArgs = <String>[
      'build',
      '--release',
      '--manifest-path',
      manifestPath,
      '-p',
      'mgl_ffi',
      if (rustTarget != null) ...<String>['--target', rustTarget],
    ];

    final cargoDir = File(cargoExe).parent.path;
    final pathKey = Platform.isWindows
        ? (Platform.environment.keys.firstWhere(
            (k) => k.toLowerCase() == 'path',
            orElse: () => 'PATH',
          ))
        : 'PATH';
    final currentPath = Platform.environment[pathKey] ?? '';
    final pathSep = Platform.isWindows ? ';' : ':';
    final extraPaths = Platform.isWindows
        ? <String>[cargoDir]
        : <String>[cargoDir, '/opt/homebrew/bin', '/usr/local/bin'];
    final env = <String, String>{
      ...Platform.environment,
      pathKey: <String>[
        ...extraPaths,
        if (currentPath.isNotEmpty) currentPath,
      ].join(pathSep),
    };

    // Configure Android NDK clang linker automatically when cross-compiling for Android.
    if (targetOS == OS.android && rustTarget != null) {
      _configureAndroidNdkEnv(
        env: env,
        rustTarget: rustTarget,
        targetArch: targetArch,
        apiLevel: codeConfig.android.targetNdkApi,
      );
    }

    final result = await Process.run(
      cargoExe,
      cargoArgs,
      workingDirectory: packageRoot.path,
      environment: env,
    );
    if (result.exitCode != 0) {
      throw ProcessException(
        cargoExe,
        cargoArgs,
        'cargo build failed (exit ${result.exitCode}):\n'
        '${result.stdout}\n${result.stderr}',
        result.exitCode,
      );
    }

    final libName = _dynamicLibFileName(targetOS);
    final builtLibPath = rustTarget == null
        ? rustDir.uri.resolve('target/release/$libName')
        : rustDir.uri.resolve('target/$rustTarget/release/$libName');
    final builtLibFile = File.fromUri(builtLibPath);
    if (!builtLibFile.existsSync()) {
      throw StateError('Expected compiled library at ${builtLibFile.path}');
    }

    final outLibFile = File.fromUri(input.outputDirectory.resolve(libName));
    await outLibFile.parent.create(recursive: true);
    await builtLibFile.copy(outLibFile.path);

    // Fix install_name on macOS/iOS so Frameworks/@rpath loading works cleanly.
    if (Platform.isMacOS && (targetOS == OS.macOS || targetOS == OS.iOS)) {
      await Process.run('install_name_tool', <String>[
        '-id',
        '@rpath/$libName',
        outLibFile.path,
      ]);
    }

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: 'mgl_ffi',
        linkMode: DynamicLoadingBundled(),
        file: outLibFile.uri,
      ),
    );
  });
}

Directory _resolveRustDir(Directory packageRoot) {
  final candidates = <Uri>[
    packageRoot.uri.resolve('../../rust/'),
    packageRoot.uri.resolve('rust/'),
  ];
  for (final uri in candidates) {
    final dir = Directory.fromUri(uri);
    if (File.fromUri(dir.uri.resolve('Cargo.toml')).existsSync()) {
      return dir;
    }
  }
  throw StateError(
    'Unable to locate Rust workspace Cargo.toml relative to ${packageRoot.path}',
  );
}

void _addRustDependencies(Directory rustDir, BuildOutputBuilder output) {
  final staticFiles = <String>[
    'Cargo.toml',
    'Cargo.lock',
    'mgl_core/Cargo.toml',
    'mgl_ffi/Cargo.toml',
    'mgl_ffi/build.rs',
    'mgl_ffi/cbindgen.toml',
  ];
  for (final rel in staticFiles) {
    final file = File.fromUri(rustDir.uri.resolve(rel));
    if (file.existsSync()) {
      output.dependencies.add(file.uri);
    }
  }

  for (final sub in <String>['mgl_core/src', 'mgl_ffi/src']) {
    final dir = Directory.fromUri(rustDir.uri.resolve('$sub/'));
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.rs')) {
        output.dependencies.add(entity.uri);
      }
    }
  }
}

String _findCargoExecutable() {
  if (Platform.isWindows) {
    final userProfile = Platform.environment['USERPROFILE'] ?? '';
    final cargoHome = Platform.environment['CARGO_HOME'] ?? '';
    final candidates = <String>[
      if (cargoHome.isNotEmpty) '$cargoHome\\bin\\cargo.exe',
      if (userProfile.isNotEmpty) '$userProfile\\.cargo\\bin\\cargo.exe',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        return path;
      }
    }
    return 'cargo.exe';
  }
  final home = Platform.environment['HOME'] ?? '';
  final cargoHome = Platform.environment['CARGO_HOME'] ?? '';
  final candidates = <String>[
    if (cargoHome.isNotEmpty) '$cargoHome/bin/cargo',
    if (home.isNotEmpty) '$home/.cargo/bin/cargo',
    '/opt/homebrew/bin/cargo',
    '/usr/local/bin/cargo',
  ];
  for (final path in candidates) {
    if (File(path).existsSync()) {
      return path;
    }
  }
  return 'cargo';
}

String _dynamicLibFileName(OS os) {
  if (os == OS.macOS || os == OS.iOS) return 'libmgl_ffi.dylib';
  if (os == OS.windows) return 'mgl_ffi.dll';
  return 'libmgl_ffi.so';
}

String _rustTargetTriple({
  required OS targetOS,
  required Architecture targetArch,
  IOSSdk? iosSdk,
}) {
  if (targetOS == OS.macOS) {
    return switch (targetArch) {
      Architecture.arm64 => 'aarch64-apple-darwin',
      Architecture.x64 => 'x86_64-apple-darwin',
      _ => throw UnsupportedError('Unsupported macOS arch: $targetArch'),
    };
  }
  if (targetOS == OS.iOS) {
    final isSim = iosSdk == IOSSdk.iPhoneSimulator;
    return switch (targetArch) {
      Architecture.arm64 =>
        isSim ? 'aarch64-apple-ios-sim' : 'aarch64-apple-ios',
      Architecture.x64 => 'x86_64-apple-ios',
      _ => throw UnsupportedError('Unsupported iOS arch: $targetArch'),
    };
  }
  if (targetOS == OS.android) {
    return switch (targetArch) {
      Architecture.arm64 => 'aarch64-linux-android',
      Architecture.arm => 'armv7-linux-androideabi',
      Architecture.x64 => 'x86_64-linux-android',
      Architecture.ia32 => 'i686-linux-android',
      _ => throw UnsupportedError('Unsupported Android arch: $targetArch'),
    };
  }
  if (targetOS == OS.linux) {
    return switch (targetArch) {
      Architecture.x64 => 'x86_64-unknown-linux-gnu',
      Architecture.arm64 => 'aarch64-unknown-linux-gnu',
      _ => throw UnsupportedError('Unsupported Linux arch: $targetArch'),
    };
  }
  if (targetOS == OS.windows) {
    return switch (targetArch) {
      Architecture.x64 => 'x86_64-pc-windows-msvc',
      Architecture.arm64 => 'aarch64-pc-windows-msvc',
      _ => throw UnsupportedError('Unsupported Windows arch: $targetArch'),
    };
  }
  throw UnsupportedError('Unsupported target OS: $targetOS');
}

void _configureAndroidNdkEnv({
  required Map<String, String> env,
  required String rustTarget,
  required Architecture targetArch,
  required int apiLevel,
}) {
  final tripleUpper = rustTarget.toUpperCase().replaceAll('-', '_');
  final linkerEnvKey = 'CARGO_TARGET_${tripleUpper}_LINKER';
  if ((env[linkerEnvKey] ?? '').isNotEmpty) {
    return;
  }

  final ndkDir = _findAndroidNdkDir(env);
  if (ndkDir == null) {
    return;
  }

  final hostTag = Platform.isMacOS
      ? 'darwin-x86_64'
      : Platform.isLinux
      ? 'linux-x86_64'
      : 'windows-x86_64';
  final binDir = Directory('${ndkDir.path}/toolchains/llvm/prebuilt/$hostTag/bin');
  if (!binDir.existsSync()) {
    return;
  }

  final clangPrefix = switch (targetArch) {
    Architecture.arm64 => 'aarch64-linux-android',
    Architecture.arm => 'armv7a-linux-androideabi',
    Architecture.x64 => 'x86_64-linux-android',
    Architecture.ia32 => 'i686-linux-android',
    _ => throw UnsupportedError('Unsupported Android arch: $targetArch'),
  };
  final api = apiLevel < 21 ? 21 : apiLevel;
  final ext = Platform.isWindows ? '.cmd' : '';
  final clangPath = '${binDir.path}/$clangPrefix$api-clang$ext';
  final arPath = '${binDir.path}/llvm-ar${Platform.isWindows ? '.exe' : ''}';

  if (File(clangPath).existsSync()) {
    env[linkerEnvKey] = clangPath;
    final tripleLower = rustTarget.replaceAll('-', '_');
    env['CC_$tripleLower'] = clangPath;
  }
  if (File(arPath).existsSync()) {
    final tripleLower = rustTarget.replaceAll('-', '_');
    env['AR_$tripleLower'] = arPath;
  }
}

Directory? _findAndroidNdkDir(Map<String, String> env) {
  for (final key in <String>['ANDROID_NDK_HOME', 'ANDROID_NDK_ROOT', 'NDK_HOME']) {
    final val = env[key];
    if (val != null && val.isNotEmpty && Directory(val).existsSync()) {
      return Directory(val);
    }
  }
  final home = env['HOME'] ?? '';
  final sdkCandidates = <String>[
    if ((env['ANDROID_HOME'] ?? '').isNotEmpty) env['ANDROID_HOME']!,
    if ((env['ANDROID_SDK_ROOT'] ?? '').isNotEmpty) env['ANDROID_SDK_ROOT']!,
    if (home.isNotEmpty) '$home/Library/Android/sdk',
    if (home.isNotEmpty) '$home/Android/Sdk',
  ];
  for (final sdk in sdkCandidates) {
    final ndkRoot = Directory('$sdk/ndk');
    if (!ndkRoot.existsSync()) continue;
    final versions = ndkRoot
        .listSync()
        .whereType<Directory>()
        .where((d) => Directory('${d.path}/toolchains/llvm').existsSync())
        .toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    if (versions.isNotEmpty) {
      return versions.first;
    }
  }
  return null;
}
