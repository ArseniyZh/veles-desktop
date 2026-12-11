enum ModelKind {
  gigaam('gigaam-v3-e2e-rnnt'),
  segmentation('pyannote-segmentation-3-0'),
  speakerEmbedding('nemo-titanet-small');

  const ModelKind(this.id);
  final String id;
}

class ModelDownload {
  const ModelDownload({
    required this.kind,
    required this.bytes,
    required this.source,
  });
  final ModelKind kind;
  final int bytes;
  final Uri source;

  factory ModelDownload.decode(Object? value) {
    if (value case {
      'id': final String id,
      'bytes': final int bytes,
      'sourceUrl': final String source,
    }) {
      final ModelKind? kind = ModelKind.values
          .where((ModelKind item) => item.id == id)
          .firstOrNull;
      final Uri? url = Uri.tryParse(source);
      if (kind != null &&
          bytes > 0 &&
          url != null &&
          url.scheme == 'https' &&
          const ['huggingface.co', 'github.com'].contains(url.host) &&
          url.userInfo.isEmpty &&
          !url.hasPort) {
        return ModelDownload(kind: kind, bytes: bytes, source: url);
      }
    }
    throw const FormatException('Некорректные сведения о модели.');
  }
}
