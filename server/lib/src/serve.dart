import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;

import 'background.dart';

/// Serves [handler] on [address] and [port], with HTTPS if there is a
/// [securityContext]. Like shelf's own `serve`, but what goes wrong is told
/// to [log] without the address and the contents it went wrong with: shelf
/// prints both, and an address may hold the name of a medical document
/// (#720).
///
/// A connection that asks nothing, or never finishes the head of a request,
/// is closed after [idle], at the latest after twice as long (#732). Answers
/// still on their way and the connection for hints are not idle. There is no
/// limit per address: behind a proxy everybody has the same one.
Future<HttpServer> serveFamio(
  Handler handler,
  Object address,
  int port, {
  required void Function(String line) log,
  SecurityContext? securityContext,
  Duration idle = const Duration(seconds: 75),
}) async {
  final server = securityContext == null
      ? await HttpServer.bind(address, port)
      : await HttpServer.bindSecure(address, port, securityContext);
  server.idleTimeout = idle;
  server.listen((request) async {
    try {
      if (!_wellFormed(request)) {
        // What shelf would print the whole address of.
        request.response.statusCode = HttpStatus.badRequest;
        return await request.response.close();
      }
      // No "X-Powered-By" header: it only tells attackers what runs here.
      await io.handleRequest(request, handler, poweredByHeader: null);
    } catch (error, stack) {
      // The answer broke off: whoever asked has gone, or a file could not
      // be read to its end.
      if (error is HttpException || error is SocketException) return;
      log('${errorWithoutContents(error)} ${famioFrames(stack)}'.trimRight());
    }
  });
  return server;
}

/// Whether shelf can make a request of it.
bool _wellFormed(HttpRequest request) {
  try {
    Request(request.method, request.requestedUri);
    return true;
  } catch (_) {
    return false;
  }
}
