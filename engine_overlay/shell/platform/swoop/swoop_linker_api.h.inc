/**
 * Attach bytecode from [source_function] onto [target_function] so later
 * invokes of the target run the DART_DYNAMIC_MODULES interpreter (no JIT).
 *
 * Both handles must be Function objects. The source must already HaveBytecode
 * (e.g. a top-level from Dart_LoadLibraryFromBytecode). On AOT/PRECOMPILED,
 * this steals the bytecode object (source slot cleared without ClearCode).
 *
 * \return Success, or an error handle.
 */
DART_EXPORT DART_API_WARN_UNUSED_RESULT Dart_Handle
Dart_FunctionAttachBytecodeFrom(Dart_Handle target_function,
                                Dart_Handle source_function);
