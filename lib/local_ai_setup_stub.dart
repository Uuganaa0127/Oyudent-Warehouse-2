import 'local_ai_setup.dart';

class LocalAiService implements LocalAiSetup {
  @override
  Future<LocalAiStatus> probe() async => const LocalAiStatus();
  @override
  Future<LocalAiStatus> start() async =>
      throw const FormatException('hardware');
  @override
  Future<LocalAiStatus> install(
    LocalAiProgress progress, {
    required LocalAiStatus approved,
  }) async => throw const FormatException('hardware');
  @override
  void cancel() {}
}
