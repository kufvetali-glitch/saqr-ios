#include <Python/Python.h>
#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
#include "Bridge.h"

saqr_progress_fn saqr_on_progress = NULL;

/// _saqr.js(code): runs a script and returns what it wrote with console.log.
static PyObject *run_js(PyObject *self, PyObject *arg) {
    const char *code = PyUnicode_AsUTF8(arg);
    if (!code) return NULL;
    NSString *out = nil, *problem = nil;
    Py_BEGIN_ALLOW_THREADS
    @autoreleasepool {
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        JSContext *c = [[JSContext alloc] init];
        c[@"__out"] = ^(NSString *s) { [lines addObject:s ?: @""]; };
        [c evaluateScript:@"var console = {}; console.log = function () { __out(Array.prototype.map.call(arguments, String).join(' ')); };"
                           "console.error = console.warn = console.info = console.debug = function () {};"];
        [c evaluateScript:[NSString stringWithUTF8String:code]];
        if (c.exception) problem = [c.exception toString] ?: @"unknown error";
        else out = [lines componentsJoinedByString:@"\n"];
    }
    Py_END_ALLOW_THREADS
    if (problem) { PyErr_SetString(PyExc_RuntimeError, problem.UTF8String); return NULL; }
    return PyUnicode_FromString(out.UTF8String);
}

static PyObject *progress(PyObject *self, PyObject *args) {
    const char *id; long long done, total;
    if (!PyArg_ParseTuple(args, "sLL", &id, &done, &total)) return NULL;
    return PyBool_FromLong(saqr_on_progress && saqr_on_progress(id, done, total));
}

static PyMethodDef methods[] = { {"js", run_js, METH_O, NULL}, {"progress", progress, METH_VARARGS, NULL}, {NULL} };
static struct PyModuleDef module = { PyModuleDef_HEAD_INIT, "_saqr", NULL, -1, methods };
static PyObject *init_module(void) { return PyModule_Create(&module); }

static PyObject *engine_call = NULL;

static char *problem(void) {
    PyObject *e = PyErr_GetRaisedException(), *s = e ? PyObject_Str(e) : NULL;
    const char *t = s ? PyUnicode_AsUTF8(s) : NULL;
    char *r = strdup(t ?: "unknown Python error");
    Py_XDECREF(s); Py_XDECREF(e); PyErr_Clear();
    return r;
}

char *saqr_python_start(const char *home, const char *engine, const char *cache) {
    PyImport_AppendInittab("_saqr", init_module);
    PyPreConfig pre; PyPreConfig_InitPythonConfig(&pre);
    pre.utf8_mode = 1; pre.use_environment = 0; pre.configure_locale = 0;
    PyStatus st = Py_PreInitialize(&pre);
    if (PyStatus_Exception(st)) return strdup(st.err_msg ?: "preinit");
    PyConfig c; PyConfig_InitPythonConfig(&c);
    c.use_environment = 0; c.install_signal_handlers = 0; c.buffered_stdio = 0; c.site_import = 0; c.parse_argv = 0; c.user_site_directory = 0;
    // The app's own folder is read-only, so compiled files go to the cache folder. Without them every launch would compile all of yt-dlp again.
    c.write_bytecode = 1;
    PyConfig_SetBytesString(&c, &c.pycache_prefix, cache);
    PyConfig_SetBytesString(&c, &c.home, home);
    c.module_search_paths_set = 1;
    char path[2048]; const char *parts[] = { "%s/lib/python3.13", "%s/lib/python3.13/lib-dynload" };
    for (int i = 0; i < 2; i++) { snprintf(path, sizeof path, parts[i], home); wchar_t *w = Py_DecodeLocale(path, NULL); PyWideStringList_Append(&c.module_search_paths, w); PyMem_RawFree(w); }
    wchar_t *w = Py_DecodeLocale(engine, NULL); PyWideStringList_Append(&c.module_search_paths, w); PyMem_RawFree(w);
    st = Py_InitializeFromConfig(&c);
    PyConfig_Clear(&c);
    if (PyStatus_Exception(st)) return strdup(st.err_msg ?: "init");
    char *r = NULL;
    PyObject *m = PyImport_ImportModule("saqr_engine");
    if (m) { engine_call = PyObject_GetAttrString(m, "call"); Py_DECREF(m); }
    if (!engine_call) r = problem();
    PyEval_SaveThread();
    return r;
}

char *saqr_python_call(const char *json) {
    PyGILState_STATE g = PyGILState_Ensure();
    PyObject *a = PyObject_CallFunction(engine_call, "s", json);
    const char *t = a ? PyUnicode_AsUTF8(a) : NULL;
    char *r;
    if (t) r = strdup(t);
    else {
        char *p = problem();
        r = strdup("{\"error\": \"engine\"}"); NSLog(@"engine: %s", p); free(p);
    }
    Py_XDECREF(a);
    PyGILState_Release(g);
    return r;
}
