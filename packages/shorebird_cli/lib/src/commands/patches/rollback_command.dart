import 'package:collection/collection.dart';
import 'package:mason_logger/mason_logger.dart';
import 'package:shorebird_cli/src/code_push_client_wrapper.dart';
import 'package:shorebird_cli/src/common_arguments.dart';
import 'package:shorebird_cli/src/deployment_track.dart';
import 'package:shorebird_cli/src/json_output.dart';
import 'package:shorebird_cli/src/logging/shorebird_logger.dart';
import 'package:shorebird_cli/src/shorebird_command.dart';
import 'package:shorebird_cli/src/third_party/flutter_tools/lib/src/base/process.dart';
import 'package:shorebird_code_push_client/shorebird_code_push_client.dart';

/// {@template rollback_command}
/// Rolls a track back to a previously published patch.
///
/// Sample usage:
/// ```sh
/// shorebird patches rollback --release-version=1.0.0+1 --patch-number=1
/// ```
///
/// {@endtemplate}
class RollbackCommand extends ShorebirdCommand {
  /// {@macro rollback_command}
  RollbackCommand() {
    argParser
      ..addOption(
        CommonArguments.releaseVersionArg.name,
        help: CommonArguments.patchReleaseVersionDescription,
        mandatory: true,
      )
      ..addOption(
        'patch-number',
        help: 'The number of the (already published) patch to roll back to.',
        mandatory: true,
      )
      ..addOption(
        'track',
        help:
            'The deployment track to roll back '
            '("stable", "beta", "staging", or any custom track name).',
        defaultsTo: DeploymentTrack.stable.channel,
      )
      ..addOption(
        CommonArguments.appIdArg.name,
        help: CommonArguments.appIdArg.description,
      )
      ..addOption(
        CommonArguments.flavorArg.name,
        help: 'The product flavor to use when building the app.',
      );
  }

  @override
  String get name => 'rollback';

  @override
  String get description =>
      'Rolls a track back to a previously published patch.\n\n'
      '${styleBold.wrap('Note:')} this only affects future patch checks. '
      'Devices that already installed a newer patch will keep running it — '
      'this does not force them back. Only the Shorebird console can do '
      'that.\n\n'
      'Example output:\n'
      '  Rolled back track stable to patch 1 on release 1.0.0+1!\n\n'
      '${ShorebirdCommand.jsonHint('shorebird patches rollback --release-version 1.0.0+1 --patch-number 1 --app-id <id> --json')}';

  @override
  Future<int> run() async {
    final (:appId, :errorCode) = await resolveAppId();
    if (errorCode != null) return errorCode;

    final releaseVersion =
        results[CommonArguments.releaseVersionArg.name] as String;
    final patchNumber = int.parse(results['patch-number'] as String);
    final track = results['track'] as String;

    final Release release;
    final List<ReleasePatch> patches;
    try {
      release = await codePushClientWrapper.getRelease(
        appId: appId,
        releaseVersion: releaseVersion,
      );
      patches = await codePushClientWrapper.getReleasePatches(
        appId: appId,
        releaseId: release.id,
      );
    } on ProcessExit catch (e) {
      if (isJsonMode) {
        emitJsonError(
          code: JsonErrorCode.fetchFailed,
          message: 'Failed to fetch patches for release "$releaseVersion".',
        );
        return e.exitCode;
      }
      rethrow;
    }

    if (patches.isEmpty) {
      if (isJsonMode) {
        emitJsonError(
          code: JsonErrorCode.usageError,
          message: 'No patches found for release "$releaseVersion".',
        );
        return ExitCode.usage.code;
      }
      logger.err('No patches found for release $releaseVersion');
      return ExitCode.usage.code;
    }

    final patch = patches.firstWhereOrNull((p) => p.number == patchNumber);
    if (patch == null) {
      if (isJsonMode) {
        emitJsonError(
          code: JsonErrorCode.usageError,
          message:
              'No patch found with number $patchNumber '
              'for release "$releaseVersion".',
        );
        return ExitCode.usage.code;
      }
      logger
        ..err('No patch found with number $patchNumber')
        ..info('Available patches: ${patches.map((p) => p.number).join(', ')}');
      return ExitCode.usage.code;
    }

    final channel = await codePushClientWrapper.maybeGetChannel(
      appId: appId,
      name: track,
    );
    if (channel == null) {
      if (isJsonMode) {
        emitJsonError(
          code: JsonErrorCode.usageError,
          message: 'Track "$track" does not exist.',
          hint:
              'Rollback requires a track that has already received a '
              'published patch.',
        );
        return ExitCode.usage.code;
      }
      logger.err(
        'No track named ${lightCyan.wrap(track)} found. Rollback requires '
        'a track that has already received a published patch.',
      );
      return ExitCode.usage.code;
    }

    if (patch.channel == track) {
      if (isJsonMode) {
        emitJsonError(
          code: JsonErrorCode.usageError,
          message:
              'Patch $patchNumber is already the active patch on '
              'track "$track".',
        );
        return ExitCode.usage.code;
      }
      logger.err(
        'Patch ${patch.number} is already the active patch on track $track',
      );
      return ExitCode.usage.code;
    }

    try {
      await codePushClientWrapper.promotePatch(
        appId: appId,
        patchId: patch.id,
        channel: channel,
      );
    } on ProcessExit catch (e) {
      if (isJsonMode) {
        emitJsonError(
          code: JsonErrorCode.softwareError,
          message:
              'Failed to roll back track "$track" to patch $patchNumber '
              'of release "$releaseVersion".',
        );
        return e.exitCode;
      }
      rethrow;
    }

    if (isJsonMode) {
      emitJsonSuccess({
        'release_version': releaseVersion,
        'patch_number': patchNumber,
        'track': track,
      });
      return ExitCode.success.code;
    }

    logger
      ..success(
        'Rolled back track $track to patch $patchNumber on release '
        '$releaseVersion!',
      )
      ..info(
        'Note: devices that already installed a newer patch are not '
        'affected by this change.',
      );

    return ExitCode.success.code;
  }
}
