@TestOn('browser')
@Tags(['browser'])
library;

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:askance/ui/decodable/decodable_image.dart';
import 'package:flutter_test/flutter_test.dart';

/// A 16 by 12 still AVIF, the format browsers save off much of the web.
final _avif = base64Decode(
  'AAAAIGZ0eXBhdmlmAAAAAGF2aWZtaWYxbWlhZk1BMUIAAAD5bWV0YQAAAAAAAAAvaGRscgAAAAAAAAAAcGljdAAAAAAAAAAAAAAAAFBpY3R1cmVIYW5kbGVyAAAAAA5waXRtAAAAAAABAAAAHmlsb2MAAAAARAAAAQABAAAAAQAAASEAAAD4AAAAKGlpbmYAAAAAAAEAAAAaaW5mZQIAAAAAAQAAYXYwMUNvbG9yAAAAAGppcHJwAAAAS2lwY28AAAAUaXNwZQAAAAAAAAAQAAAADAAAABBwaXhpAAAAAAMICAgAAAAMYXYxQ4EADAAAAAATY29scm5jbHgAAgACAAIAAAAAF2lwbWEAAAAAAAAAAQABBAECgwQAAAEAbWRhdAoKAAAAAZ/Y1fIAgDLpARAAl4AQQIIB95Avq3dG6matjGpbfjwSJY+P8bwOX20Qwh/YKjI1hS+ko2Y83ELXvePHa11epzv/+KGwNp5Uqx4Z64wAbtapX2zt/wHYM4iojqxWFhpRI9ND6UzOQGQ/9UfgF+4n4d2EHLUo0GywjSd2T99QLixlFv5NQA0+iGivIysK+IOuCt+JqMPuuFdvr4WEHe8a4Y9EcDQgwf4VHIqO6KRPnIhJhG4ERTCXvKkExqKz4kM6Q8eCjv+TdOnGxBgzM77jKcS+ipfbt8Q5h2KQl1a5dk///BO5lCx/F4X20Y0rnk9nav3B',
);

void main() {
  // Invariant: on the web, a still AVIF coming into Askance turns into bytes
  // Flutter's web engine decodes, at the picture's own size. Chrome's
  // ImageDecoder, as Flutter drives it, rejects the AVIF itself.
  test('a picked AVIF comes out decodable, at its own size', () async {
    final picked = await decodableImage((bytes: _avif, extension: 'avif'));

    expect(picked.extension, 'jpg');
    final codec = await ui.instantiateImageCodec(picked.bytes);
    final image = (await codec.getNextFrame()).image;
    expect((image.width, image.height), (16, 12));
  });
}
