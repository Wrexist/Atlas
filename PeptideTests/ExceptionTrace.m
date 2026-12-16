// Diagnostic for the CI test-host abort: prints every Objective-C
// exception, caught or not, with the stack it was raised from.
#import <Foundation/Foundation.h>
#import <objc/objc-exception.h>

static objc_exception_preprocessor previousPreprocessor;

static id traceException(id exception) {
    if ([exception isKindOfClass:[NSException class]]) {
        NSException *e = exception;
        fprintf(stderr, "\n=== OBJC EXCEPTION %s: %s\n%s\n=== END OBJC EXCEPTION\n",
                e.name.UTF8String,
                e.reason.UTF8String ?: "",
                [NSThread callStackSymbols].description.UTF8String);
        fflush(stderr);
    }
    return previousPreprocessor ? previousPreprocessor(exception) : exception;
}

__attribute__((constructor))
static void installExceptionTrace(void) {
    previousPreprocessor = objc_setExceptionPreprocessor(traceException);
}
