// Prints the import URI of every non-platform library in a kernel dill.
import 'package:kernel/kernel.dart';

void main(List<String> args) {
  final component = loadComponentFromBinary(args.single);
  final uris = <String>{
    for (final library in component.libraries)
      if (!library.importUri.isScheme('dart')) library.importUri.toString(),
  };
  (uris.toList()..sort()).forEach(print);
}
