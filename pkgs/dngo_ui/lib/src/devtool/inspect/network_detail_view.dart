import 'dart:async';
import 'dart:typed_data';

import 'package:dartnative/dartnative.dart';

import '../../theme/host_ui_theme.dart';
import 'devtool_records.dart';
import 'devtool_widgets.dart';

/// Call detail. Summary stays first. A bottom bar swaps request and response,
/// which replaces the headers and the body.
class NetworkDetailView extends StatefulWidget {
  final HostUiThemeData theme;
  final DevToolNetworkCall call;

  const NetworkDetailView({super.key, required this.theme, required this.call});

  @override
  State<NetworkDetailView> createState() => _NetworkDetailViewState();
}

class _NetworkDetailViewState extends State<NetworkDetailView> {
  bool _response = false;
  bool _requestHeadersOpen = false;
  bool _responseHeadersOpen = false;
  bool _requestBodyOpen = false;
  bool _responseBodyOpen = false;
  final Set<String> _revealed = <String>{};
  String? _copiedKey;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  DevToolHttpMessage? get _message =>
      _response ? widget.call.response : widget.call.request;

  void _copy(String key, String text) {
    Clipboard.setData(ClipboardData(text: text));
    _copiedTimer?.cancel();
    setState(() => _copiedKey = key);
    _copiedTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      setState(() => _copiedKey = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final message = _message;
    final headersOpen = _response ? _responseHeadersOpen : _requestHeadersOpen;
    final bodyOpen = _response ? _responseBodyOpen : _requestBodyOpen;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              _summary(theme, message),
              const SizedBox(height: 10),
              _headers(theme, message, headersOpen),
              const SizedBox(height: 10),
              _body(theme, message, bodyOpen),
            ],
          ),
        ),
        _bottomBar(theme),
      ],
    );
  }

  Widget _summary(HostUiThemeData theme, DevToolHttpMessage? message) {
    final call = widget.call;
    final query = message?.query ?? const <DevToolField>[];
    return DevToolCard(
      theme: theme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                call.method,
                style: TextStyle(
                  color: devToolMethodColor(theme, call.method),
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                statusLabel(call),
                style: TextStyle(
                  color: devToolStatusColor(theme, call),
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              Text(
                formatDuration(call.duration),
                style: TextStyle(color: theme.mutedForeground, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 8),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _copy('url', call.url),
            child: Text(call.url, style: devToolMono(theme, size: 12)),
          ),
          if (_copiedKey == 'url')
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Copied',
                style: TextStyle(color: theme.primary, fontSize: 11),
              ),
            ),
          if (query.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('QUERY', style: devToolLabelStyle(theme)),
            const SizedBox(height: 6),
            for (var i = 0; i < query.length; i++)
              _fieldRow(theme, query[i], 'query-$i'),
          ],
        ],
      ),
    );
  }

  Widget _headers(
    HostUiThemeData theme,
    DevToolHttpMessage? message,
    bool expanded,
  ) {
    final headers = message?.headers ?? const <DevToolHeader>[];
    final shown = !expanded && headers.length > devToolHeaderPreviewCount
        ? headers.take(devToolHeaderPreviewCount).toList()
        : headers;
    return DevToolCard(
      theme: theme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            headers.isEmpty ? 'HEADERS' : 'HEADERS · ${headers.length}',
            style: devToolLabelStyle(theme),
          ),
          const SizedBox(height: 6),
          if (headers.isEmpty)
            Text(
              'No headers',
              style: TextStyle(color: theme.mutedForeground, fontSize: 13),
            )
          else
            for (var i = 0; i < shown.length; i++)
              _headerRow(theme, shown[i], i),
          if (headers.length > devToolHeaderPreviewCount)
            DevToolTextButton(
              theme: theme,
              label: expanded ? 'Show less' : 'View all',
              onTap: () {
                setState(() {
                  if (_response) {
                    _responseHeadersOpen = !_responseHeadersOpen;
                  } else {
                    _requestHeadersOpen = !_requestHeadersOpen;
                  }
                });
              },
            ),
        ],
      ),
    );
  }

  Widget _headerRow(HostUiThemeData theme, DevToolHeader header, int index) {
    final side = _response ? 'response' : 'request';
    final revealKey = '$side:${header.name}';
    final copyKey = 'header-$side-$index';
    final sensitive = isSensitiveHeader(header.name);
    final revealed = _revealed.contains(revealKey);
    final value = sensitive && !revealed
        ? maskHeaderValue(header.value)
        : header.value;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _copy(copyKey, '${header.name}: ${header.value}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 108,
              child: Text(
                header.name,
                style: TextStyle(color: theme.mutedForeground, fontSize: 12),
              ),
            ),
            Expanded(
              child: Text(
                _copiedKey == copyKey ? 'Copied' : value,
                style: devToolMono(
                  theme,
                  size: 12,
                  color: _copiedKey == copyKey ? theme.primary : null,
                ),
              ),
            ),
            if (sensitive)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() {
                    if (revealed) {
                      _revealed.remove(revealKey);
                    } else {
                      _revealed.add(revealKey);
                    }
                  });
                },
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(
                    revealed ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
                    size: 14,
                    color: theme.mutedForeground,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _body(
    HostUiThemeData theme,
    DevToolHttpMessage? message,
    bool expanded,
  ) {
    final kind = message?.kind ?? DevToolBodyKind.empty;
    return DevToolCard(
      theme: theme,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'BODY · ${bodyKindLabel(kind)}',
                  style: devToolLabelStyle(theme),
                ),
              ),
              if (_canCopyBody(message))
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _copy('body', message?.text ?? ''),
                  child: Text(
                    _copiedKey == 'body' ? 'Copied' : 'Copy',
                    style: TextStyle(
                      color: theme.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _bodyContent(theme, message, expanded),
        ],
      ),
    );
  }

  bool _canCopyBody(DevToolHttpMessage? message) {
    if (message == null) return false;
    switch (message.kind) {
      case DevToolBodyKind.text:
      case DevToolBodyKind.json:
      case DevToolBodyKind.form:
        return message.text != null && message.text!.isNotEmpty;
      default:
        return false;
    }
  }

  Widget _bodyContent(
    HostUiThemeData theme,
    DevToolHttpMessage? message,
    bool expanded,
  ) {
    if (_response && message == null) {
      final error = widget.call.error;
      return Text(
        error == null || error.isEmpty ? 'No response' : error,
        style: TextStyle(color: theme.destructive, fontSize: 13),
      );
    }
    if (message == null || message.kind == DevToolBodyKind.empty) {
      return Text(
        'No body',
        style: TextStyle(color: theme.mutedForeground, fontSize: 13),
      );
    }
    switch (message.kind) {
      case DevToolBodyKind.image:
        return _imageBlock(
          theme,
          message.bytes,
          message.contentType,
          message.byteLength,
        );
      case DevToolBodyKind.font:
        return _fontBlock(theme, message.font, message.byteLength);
      case DevToolBodyKind.multipart:
        return _multipartBlock(theme, message.parts, expanded);
      case DevToolBodyKind.form:
        return _fieldsBlock(theme, message.fields, 'form', expanded);
      case DevToolBodyKind.json:
      case DevToolBodyKind.text:
        return _textBlock(
          theme,
          message.displayText ?? message.text ?? '',
          expanded,
        );
      case DevToolBodyKind.binary:
        return Text(
          'Binary · ${formatByteSize(message.byteLength)}',
          style: TextStyle(color: theme.mutedForeground, fontSize: 13),
        );
      case DevToolBodyKind.empty:
        return Text(
          'No body',
          style: TextStyle(color: theme.mutedForeground, fontSize: 13),
        );
    }
  }

  Widget _textBlock(HostUiThemeData theme, String text, bool expanded) {
    final window = windowText(
      text,
      maxLines: devToolBodyPreviewLines,
      expanded: expanded,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(window.visible, style: devToolMono(theme, size: 12)),
        if (window.hasMore)
          DevToolTextButton(
            theme: theme,
            label: expanded ? 'Show less' : 'View all',
            onTap: _toggleBody,
          ),
      ],
    );
  }

  Widget _fieldsBlock(
    HostUiThemeData theme,
    List<DevToolField> fields,
    String prefix,
    bool expanded,
  ) {
    if (fields.isEmpty) {
      return Text(
        'No fields',
        style: TextStyle(color: theme.mutedForeground, fontSize: 13),
      );
    }
    final shown = !expanded && fields.length > devToolBodyPreviewLines
        ? fields.take(devToolBodyPreviewLines).toList()
        : fields;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < shown.length; i++)
          _fieldRow(theme, shown[i], '$prefix-$i'),
        if (fields.length > devToolBodyPreviewLines)
          DevToolTextButton(
            theme: theme,
            label: expanded ? 'Show less' : 'View all',
            onTap: _toggleBody,
          ),
      ],
    );
  }

  void _toggleBody() {
    setState(() {
      if (_response) {
        _responseBodyOpen = !_responseBodyOpen;
      } else {
        _requestBodyOpen = !_requestBodyOpen;
      }
    });
  }

  Widget _fieldRow(HostUiThemeData theme, DevToolField field, String key) {
    final copied = _copiedKey == key;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _copy(key, '${field.name}=${field.value}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 108,
              child: Text(
                field.name,
                style: TextStyle(color: theme.mutedForeground, fontSize: 12),
              ),
            ),
            Expanded(
              child: Text(
                copied ? 'Copied' : field.value,
                style: devToolMono(
                  theme,
                  size: 12,
                  color: copied ? theme.primary : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _multipartBlock(
    HostUiThemeData theme,
    List<DevToolBodyPart> parts,
    bool expanded,
  ) {
    if (parts.isEmpty) {
      return Text(
        'No parts',
        style: TextStyle(color: theme.mutedForeground, fontSize: 13),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < parts.length; i++) ...[
          if (i > 0) ...[
            const SizedBox(height: 8),
            Divider(color: theme.border, thickness: 1),
            const SizedBox(height: 8),
          ],
          _partBlock(theme, parts[i], expanded),
        ],
      ],
    );
  }

  Widget _partBlock(
    HostUiThemeData theme,
    DevToolBodyPart part,
    bool expanded,
  ) {
    final title = part.filename ?? part.name;
    final meta = [
      part.contentType ?? bodyKindLabel(part.kind),
      formatByteSize(part.byteLength),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            color: theme.foreground,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (part.filename != null)
          Text(
            part.name,
            style: TextStyle(color: theme.mutedForeground, fontSize: 11),
          ),
        Text(
          meta,
          style: TextStyle(color: theme.mutedForeground, fontSize: 11),
        ),
        const SizedBox(height: 6),
        if (part.kind == DevToolBodyKind.image)
          _imageBlock(theme, part.bytes, part.contentType, part.byteLength)
        else if (part.kind == DevToolBodyKind.font)
          _fontBlock(theme, part.font, part.byteLength)
        else if (part.kind == DevToolBodyKind.json ||
            part.kind == DevToolBodyKind.text)
          _textBlock(
            theme,
            part.kind == DevToolBodyKind.json && part.text != null
                ? _safePretty(part.text!)
                : (part.text ?? ''),
            expanded,
          )
        else
          Text(
            part.text ?? bodyKindLabel(part.kind),
            style: devToolMono(theme, size: 12),
          ),
      ],
    );
  }

  String _safePretty(String raw) {
    try {
      return prettyJson(raw);
    } catch (_) {
      return raw;
    }
  }

  Widget _imageBlock(
    HostUiThemeData theme,
    Uint8List? bytes,
    String? contentType,
    int size,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (bytes != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              color: theme.background,
              width: double.infinity,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(8),
              child: Image.memory(
                bytes,
                width: 220,
                height: 140,
                fit: BoxFit.contain,
              ),
            ),
          )
        else
          Text(
            'No image bytes',
            style: TextStyle(color: theme.mutedForeground, fontSize: 13),
          ),
        const SizedBox(height: 6),
        Text(
          '${contentType ?? 'image'} · ${formatByteSize(size)}',
          style: TextStyle(color: theme.mutedForeground, fontSize: 11),
        ),
      ],
    );
  }

  Widget _fontBlock(HostUiThemeData theme, DevToolFontInfo? font, int size) {
    final family = font?.family ?? font?.fullName ?? 'Font';
    final face = [
      font?.subfamily ?? font?.format ?? 'Font',
      if (font?.glyphCount != null) '${font!.glyphCount} glyphs',
      formatByteSize(size),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          family,
          style: TextStyle(
            color: theme.foreground,
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          face,
          style: TextStyle(color: theme.mutedForeground, fontSize: 11),
        ),
        const SizedBox(height: 10),
        Text(
          'Ag',
          style: TextStyle(
            color: theme.foreground,
            fontSize: 40,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'ABCDEFGHIJKLMNOPQRSTUVWXYZ',
          style: TextStyle(color: theme.foreground, fontSize: 12),
        ),
        Text(
          'abcdefghijklmnopqrstuvwxyz',
          style: TextStyle(color: theme.foreground, fontSize: 12),
        ),
        Text(
          '0123456789',
          style: TextStyle(color: theme.foreground, fontSize: 12),
        ),
        const SizedBox(height: 6),
        Text(
          'Name read from the font file. The specimen uses the UI font.',
          style: TextStyle(color: theme.mutedForeground, fontSize: 11),
        ),
      ],
    );
  }

  Widget _bottomBar(HostUiThemeData theme) {
    return Container(
      padding: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.border)),
      ),
      child: Row(
        children: [
          _sideButton(theme, 'Request', !_response, () {
            if (_response) setState(() => _response = false);
          }),
          const SizedBox(width: 8),
          _sideButton(theme, 'Response', _response, () {
            if (!_response) setState(() => _response = true);
          }),
        ],
      ),
    );
  }

  Widget _sideButton(
    HostUiThemeData theme,
    String label,
    bool selected,
    Function onTap,
  ) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(),
        child: Container(
          height: 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? theme.primary : theme.secondary,
            borderRadius: BorderRadius.circular(100),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? theme.primaryForeground : theme.foreground,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
