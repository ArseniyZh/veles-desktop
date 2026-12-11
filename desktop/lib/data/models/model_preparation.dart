import 'package:veles_desktop/data/models/model_download.dart';

enum ModelPreparationPhase { checking, required, downloading, verifying, ready }

class ModelPreparation {
  static const int _maximumModels = 16;
  const ModelPreparation({
    required this.phase,
    required this.completedBytes,
    required this.totalBytes,
    required this.models,
    this.model,
  });
  final ModelPreparationPhase phase;
  final int completedBytes;
  final int totalBytes;
  final List<ModelDownload> models;
  final String? model;
  double get fraction => completedBytes / totalBytes;

  factory ModelPreparation.decode(Object? value) {
    if (value case {
      'phase': final String phase,
      'completedBytes': final int completed,
      'totalBytes': final int total,
      'models': final List<Object?> entries,
    }) {
      final ModelPreparationPhase? state = ModelPreparationPhase.values
          .where((ModelPreparationPhase item) => item.name == phase)
          .firstOrNull;
      final Object? model = value['model'];
      final List<ModelDownload> models = entries
          .map(ModelDownload.decode)
          .toList(growable: false);
      int catalogBytes = 0;
      for (final ModelDownload item in models) {
        if (item.bytes > total - catalogBytes) {
          throw const FormatException('Некорректный объём моделей.');
        }
        catalogBytes += item.bytes;
      }
      if (state != null &&
          total > 0 &&
          models.isNotEmpty &&
          models.length <= _maximumModels &&
          models.map((ModelDownload item) => item.kind).toSet().length ==
              models.length &&
          catalogBytes == total &&
          completed >= 0 &&
          completed <= total &&
          (state != ModelPreparationPhase.ready || completed == total) &&
          (model == null || model is String)) {
        return ModelPreparation(
          phase: state,
          completedBytes: completed,
          totalBytes: total,
          models: List<ModelDownload>.unmodifiable(models),
          model: model as String?,
        );
      }
    }
    throw const FormatException('Некорректное состояние подготовки моделей.');
  }
}
