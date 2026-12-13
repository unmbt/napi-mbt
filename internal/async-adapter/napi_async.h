/* Opaque libuv API declarations from libuv 1.40.0 (MIT; see LIBUV-LICENSE).
 * Allocate with uv_handle_size so no platform struct layout is copied. Node
 * versions supporting N-API 8 provide these APIs in their embedded libuv. */
#include <stdio.h>
typedef struct uv_async_s uv_async_t;
typedef struct uv_timer_s uv_timer_t;
typedef struct uv_handle_s uv_handle_t;
typedef struct uv_loop_s uv_loop_t;
extern size_t uv_handle_size(int type);
extern void *uv_handle_get_data(const uv_handle_t *);
extern void uv_handle_set_data(uv_handle_t *, void *);
extern int uv_async_init(uv_loop_t *, uv_async_t *, void (*)(uv_async_t *));
extern int uv_async_send(uv_async_t *);
extern int uv_timer_init(uv_loop_t *, uv_timer_t *);
extern int uv_timer_start(uv_timer_t *, void (*)(uv_timer_t *), uint64_t, uint64_t);
extern int uv_timer_stop(uv_timer_t *);
extern void uv_ref(uv_handle_t *);
extern void uv_unref(uv_handle_t *);
extern void uv_close(uv_handle_t *, void (*)(uv_handle_t *));

typedef struct {
    napi_mbt_environment *owner;
    uv_timer_t *timer;
    uv_async_t *wakeup;
    void *state;
    int32_t (*tick)(void *, int32_t);
    napi_async_cleanup_hook_handle cleanup;
    napi_async_context async_context;
    napi_ref async_resource;
    int handles_to_close;
    bool closing;
    bool handle_closing;
    bool in_tick;
} napi_mbt_async_context;

static void napi_mbt_async_timer(uv_timer_t *timer);
static void napi_mbt_async_wakeup(uv_async_t *wakeup);
static void napi_mbt_async_begin_close(napi_mbt_environment *owner);
static void napi_mbt_async_apply_delay(napi_mbt_async_context *context, int delay, bool was_closing);

static void napi_mbt_async_handle_closed(uv_handle_t *handle) {
    napi_mbt_async_context *context = uv_handle_get_data(handle);
    napi_mbt_lock();
    if (--context->handles_to_close > 0) {
        napi_mbt_unlock();
        return;
    }
    napi_mbt_environment *owner = context->owner;
    napi_async_cleanup_hook_handle cleanup = context->cleanup;
    if (owner) {
        napi_mbt_environment *previous = napi_mbt_active;
        napi_mbt_active = owner;
        if (context->state) moonbit_decref(context->state);
        if (context->async_context) {
            napi_status status = napi_async_destroy(owner->env, context->async_context);
            if (status != napi_ok) owner->cleanup_status = status;
        }
        if (context->async_resource) {
            napi_status status = napi_delete_reference(owner->env, context->async_resource);
            if (status != napi_ok) owner->cleanup_status = status;
        }
        if (owner->async_context == context) {
            owner->async_context = NULL;
            owner->async_close = NULL;
        }
        napi_mbt_active = previous;
    }
    free(context->timer);
    free(context->wakeup);
    free(context);
    if (owner && owner->cleanup_requested && owner->async_context == NULL) napi_mbt_cleanup_environment(owner);
    if (cleanup) {
        // No JavaScript can be called while an environment is shutting down.
        napi_status status = napi_remove_async_cleanup_hook(cleanup);
        if (status != napi_ok) fprintf(stderr, "napi-mbt: removing async cleanup hook failed (%d)\n", (int)status);
    }
    napi_mbt_unlock();
}

static void napi_mbt_async_apply_delay(napi_mbt_async_context *context, int delay, bool was_closing) {
    if (context->handle_closing) return;
    if (!was_closing && context->closing && delay != -2) delay = 0;
    if (delay == -2) {
        context->handle_closing = true;
        (void)uv_timer_stop(context->timer);
        uv_close((uv_handle_t *)context->timer, napi_mbt_async_handle_closed);
        uv_close((uv_handle_t *)context->wakeup, napi_mbt_async_handle_closed);
    } else if (delay >= 0) {
        uv_ref((uv_handle_t *)context->wakeup);
        int status = uv_timer_start(context->timer, napi_mbt_async_timer, (uint64_t)delay, 0);
        if (status != 0) fprintf(stderr, "napi-mbt: async timer failed (%d)\n", status);
    } else if (delay == -3) {
        (void)uv_timer_stop(context->timer);
        uv_ref((uv_handle_t *)context->wakeup);
    } else {
        (void)uv_timer_stop(context->timer);
        uv_unref((uv_handle_t *)context->wakeup);
    }
}

static void napi_mbt_async_run_tick(napi_mbt_async_context *context) {
    if (context->handle_closing || context->in_tick) return;
    napi_mbt_environment *previous = napi_mbt_active;
    napi_mbt_active = context->owner;
    napi_handle_scope scope = NULL;
    napi_callback_scope callback_scope = NULL;
    if (!context->closing) {
        napi_status status = napi_open_handle_scope(context->owner->env, &scope);
        napi_value resource, runnable;
        if (status == napi_ok) status = napi_get_reference_value(context->owner->env, context->async_resource, &resource);
        /* Opening a callback scope does not check whether Node can still enter
         * JS. During Worker::terminate, Node drains native async work before
         * running cleanup hooks, so our timer/async can fire in that interval.
         * Boolean coercion of our own plain resource cannot execute user code,
         * but does perform the Node-API execution-state check before opening. */
        if (status == napi_ok) status = napi_coerce_to_bool(context->owner->env, resource, &runnable);
        if (status == napi_ok) status = napi_open_callback_scope(context->owner->env, resource, context->async_context, &callback_scope);
        if (status != napi_ok) { context->closing = true; context->owner->closing = true; }
    }
    bool was_closing = context->closing;
    context->in_tick = true;
    int delay = context->tick(context->state, was_closing);
    context->in_tick = false;
    napi_mbt_async_apply_delay(context, delay, was_closing);
    if (callback_scope) {
        napi_status status = napi_close_callback_scope(context->owner->env, callback_scope);
        if (status != napi_ok) context->owner->cleanup_status = status;
    }
    if (scope) {
        napi_status status = napi_close_handle_scope(context->owner->env, scope);
        if (status != napi_ok) context->owner->cleanup_status = status;
    }
    napi_mbt_active = previous;
}

static void napi_mbt_async_timer(uv_timer_t *timer) {
    napi_mbt_async_context *context = uv_handle_get_data((uv_handle_t *)timer);
    napi_mbt_lock();
    napi_mbt_async_run_tick(context);
    napi_mbt_unlock();
}

static void napi_mbt_async_wakeup(uv_async_t *wakeup) {
    napi_mbt_async_context *context = uv_handle_get_data((uv_handle_t *)wakeup);
    napi_mbt_lock();
    napi_mbt_async_run_tick(context);
    napi_mbt_unlock();
}

static void napi_mbt_async_wakeup_notify(void *data) {
    napi_mbt_async_context *context = (napi_mbt_async_context *)data;
    if (context && context->wakeup && !context->handle_closing) {
        (void)uv_async_send(context->wakeup);
    }
}

static void napi_mbt_async_begin_close(napi_mbt_environment *owner) {
    napi_mbt_async_context *context = owner->async_context;
    if (context->handle_closing || context->closing) return;
    context->closing = true;
    owner->closing = true;
    uv_ref((uv_handle_t *)context->wakeup);
    int status = uv_timer_start(context->timer, napi_mbt_async_timer, 0, 0);
    if (status != 0) fprintf(stderr, "napi-mbt: async shutdown timer failed (%d)\n", status);
}

static void napi_mbt_async_cleanup(napi_async_cleanup_hook_handle handle, void *data) {
    napi_mbt_async_context *context = data;
    napi_mbt_lock();
    context->cleanup = handle;
    napi_mbt_async_begin_close(context->owner);
    napi_mbt_unlock();
}

MOONBIT_FFI_EXPORT int napi_mbt_async_has(napi_env env) {
    if (!napi_mbt_active || napi_mbt_active->env != env || !napi_mbt_active->async_context) return 0;
    napi_mbt_async_context *context = (napi_mbt_async_context *)napi_mbt_active->async_context;
    return !context->handle_closing;
}
MOONBIT_FFI_EXPORT void *napi_mbt_async_get(napi_env env) {
    (void)env;
    napi_mbt_async_context *context = napi_mbt_active->async_context;
    moonbit_incref(context->state);
    return context->state;
}
MOONBIT_FFI_EXPORT void *napi_mbt_async_wakeup_fn(void) {
    return (void *)&napi_mbt_async_wakeup_notify;
}
MOONBIT_FFI_EXPORT void *napi_mbt_async_wakeup_ctx(napi_env env) {
    if (!napi_mbt_active || napi_mbt_active->env != env) return NULL;
    return napi_mbt_active->async_context;
}
MOONBIT_FFI_EXPORT int napi_mbt_async_attach(napi_env env, void *state, int32_t (*tick)(void *, int32_t)) {
    if (!napi_mbt_active || napi_mbt_active->env != env || napi_mbt_active->closing) return 1004;
    uv_loop_t *event_loop;
    napi_status status = napi_get_uv_event_loop(env, &event_loop);
    if (status != napi_ok) return (int)status;
    napi_mbt_async_context *context = calloc(1, sizeof(*context));
    if (!context) return napi_generic_failure;
    napi_value resource, name;
    status = napi_create_object(env, &resource);
    if (status == napi_ok) status = napi_create_string_utf8(env, "napi-mbt:async", NAPI_AUTO_LENGTH, &name);
    if (status == napi_ok) status = napi_create_reference(env, resource, 1, &context->async_resource);
    if (status == napi_ok) status = napi_async_init(env, resource, name, &context->async_context);
    if (status != napi_ok) {
        if (context->async_resource) (void)napi_delete_reference(env, context->async_resource);
        free(context); return (int)status;
    }
    context->timer = calloc(1, uv_handle_size(13 /* UV_TIMER */));
    context->wakeup = calloc(1, uv_handle_size(1 /* UV_ASYNC */));
    if (!context->timer || !context->wakeup) {
        (void)napi_async_destroy(env, context->async_context);
        (void)napi_delete_reference(env, context->async_resource);
        free(context->timer); free(context->wakeup); free(context); return napi_generic_failure;
    }
    context->owner = napi_mbt_active;
    if (uv_timer_init(event_loop, context->timer) != 0) {
        (void)napi_async_destroy(env, context->async_context);
        (void)napi_delete_reference(env, context->async_resource);
        free(context->timer); free(context->wakeup); free(context); return napi_generic_failure;
    }
    uv_handle_set_data((uv_handle_t *)context->timer, context);
    if (uv_async_init(event_loop, context->wakeup, napi_mbt_async_wakeup) != 0) {
        /* Destroy N-API handles immediately while env is valid, and detach owner
         * before closing the libuv timer so close callback never touches freed owner. */
        (void)napi_async_destroy(env, context->async_context);
        (void)napi_delete_reference(env, context->async_resource);
        context->async_context = NULL;
        context->async_resource = NULL;
        context->owner = NULL;
        free(context->wakeup);
        context->wakeup = NULL;
        context->handles_to_close = 1;
        context->handle_closing = true;
        uv_close((uv_handle_t *)context->timer, napi_mbt_async_handle_closed);
        return napi_generic_failure;
    }
    uv_handle_set_data((uv_handle_t *)context->wakeup, context);
    uv_unref((uv_handle_t *)context->wakeup);
    context->handles_to_close = 2;
    context->tick = tick;
    status = napi_add_async_cleanup_hook(env, napi_mbt_async_cleanup, context, &context->cleanup);
    if (status != napi_ok) {
        (void)napi_async_destroy(env, context->async_context);
        (void)napi_delete_reference(env, context->async_resource);
        context->async_context = NULL;
        context->async_resource = NULL;
        context->owner = NULL;
        context->cleanup = NULL;
        context->handle_closing = true;
        uv_close((uv_handle_t *)context->timer, napi_mbt_async_handle_closed);
        uv_close((uv_handle_t *)context->wakeup, napi_mbt_async_handle_closed);
        return (int)status;
    }
    context->state = state;
    moonbit_incref(state);
    napi_mbt_active->async_context = context;
    napi_mbt_active->async_close = napi_mbt_async_begin_close;
    return (int)napi_ok;
}
MOONBIT_FFI_EXPORT int napi_mbt_async_schedule(napi_env env) {
    if (!napi_mbt_active || napi_mbt_active->env != env || napi_mbt_active->closing) return 1004;
    napi_mbt_async_context *context = napi_mbt_active->async_context;
    if (!context || context->handle_closing) return 1004;
    if (context->in_tick) return napi_ok;
    uv_ref((uv_handle_t *)context->wakeup);
    return uv_timer_start(context->timer, napi_mbt_async_timer, 0, 0) == 0 ? napi_ok : napi_generic_failure;
}
MOONBIT_FFI_EXPORT int napi_mbt_async_drive(napi_env env) {
    if (!napi_mbt_active || napi_mbt_active->env != env || napi_mbt_active->closing) return 1004;
    napi_mbt_async_context *context = napi_mbt_active->async_context;
    if (!context || context->handle_closing || context->closing) return 1004;
    if (context->in_tick) return napi_ok;
    bool was_closing = context->closing;
    context->in_tick = true;
    int delay = context->tick(context->state, was_closing);
    context->in_tick = false;
    napi_mbt_async_apply_delay(context, delay, was_closing);
    return napi_ok;
}
MOONBIT_FFI_EXPORT void napi_mbt_async_tick_from_host(napi_env env) {
    if (!napi_mbt_active || napi_mbt_active->env != env || napi_mbt_active->closing) return;
    napi_mbt_async_context *context = napi_mbt_active->async_context;
    if (!context || context->handle_closing || context->closing || context->in_tick) return;
    napi_mbt_async_run_tick(context);
}
MOONBIT_FFI_EXPORT int napi_mbt_async_closing(napi_env env) {
    return !napi_mbt_active || napi_mbt_active->env != env || napi_mbt_active->closing;
}

/* Lightweight C-layer Promise holder: caches globalThis.Promise and a single C
 * executor callback per environment, keeping unsettled resolver refs in an
 * intrusive list so Worker teardown deletes them without entering JS.
 * Stored in an independent per-env record so napi_async.h remains compatible
 * with previously published unmbt/napi-mbt/runtime headers. */
typedef struct {
    napi_ref resolve_ref;
    napi_ref reject_ref;
    bool captured;
} napi_mbt_pending_promise;

typedef struct napi_mbt_promise_env napi_mbt_promise_env;

typedef struct napi_mbt_async_promise {
    napi_mbt_promise_env *penv;
    struct napi_mbt_async_promise *next;
    struct napi_mbt_async_promise *prev;
    napi_ref resolve_ref;
    napi_ref reject_ref;
    bool settled;
    bool owner_alive;
    bool handle_gone;
} napi_mbt_async_promise;

struct napi_mbt_promise_env {
    napi_env env;
    napi_mbt_environment *owner;
    napi_mbt_thread thread;
    struct napi_mbt_promise_env *next;
    napi_ref promise_ctor_ref;
    napi_ref promise_executor_ref;
    napi_mbt_pending_promise *pending_promise;
    napi_mbt_async_promise *async_promises;
};

static napi_mbt_promise_env *napi_mbt_promise_envs = NULL;
static NAPI_MBT_TLS napi_mbt_promise_env *napi_mbt_tls_promise_env = NULL;

typedef struct {
    napi_mbt_async_promise *promise;
} napi_mbt_async_promise_handle;

static void napi_mbt_async_promise_unlink(napi_mbt_async_promise *p) {
    if (!p->owner_alive || !p->penv) return;
    if (p->prev) p->prev->next = p->next;
    else p->penv->async_promises = p->next;
    if (p->next) p->next->prev = p->prev;
    p->next = p->prev = NULL;
    p->owner_alive = false;
    p->penv = NULL;
}

static void napi_mbt_promise_env_cleanup(void *data) {
    napi_mbt_lock();
    napi_mbt_promise_env *penv = (napi_mbt_promise_env *)data;
    while (penv->async_promises) {
        napi_mbt_async_promise *p = penv->async_promises;
        if (p->resolve_ref) {
            (void)napi_delete_reference(penv->env, p->resolve_ref);
            p->resolve_ref = NULL;
        }
        if (p->reject_ref) {
            (void)napi_delete_reference(penv->env, p->reject_ref);
            p->reject_ref = NULL;
        }
        p->settled = true;
        napi_mbt_async_promise_unlink(p);
        if (p->handle_gone) free(p);
    }
    if (penv->promise_ctor_ref) {
        (void)napi_delete_reference(penv->env, penv->promise_ctor_ref);
        penv->promise_ctor_ref = NULL;
    }
    if (penv->promise_executor_ref) {
        (void)napi_delete_reference(penv->env, penv->promise_executor_ref);
        penv->promise_executor_ref = NULL;
    }
    if (napi_mbt_tls_promise_env == penv) napi_mbt_tls_promise_env = NULL;
    napi_mbt_promise_env **entry = &napi_mbt_promise_envs;
    while (*entry && *entry != penv) entry = &(*entry)->next;
    if (*entry) *entry = penv->next;
    free(penv);
    napi_mbt_unlock();
}

static napi_mbt_promise_env *napi_mbt_promise_env_get(napi_env env, napi_mbt_environment *owner) {
    if (napi_mbt_tls_promise_env && napi_mbt_tls_promise_env->env == env) {
        return napi_mbt_tls_promise_env;
    }
    for (napi_mbt_promise_env *cur = napi_mbt_promise_envs; cur; cur = cur->next) {
        if (cur->env == env) {
            napi_mbt_tls_promise_env = cur;
            return cur;
        }
    }
    napi_mbt_promise_env *penv = calloc(1, sizeof(*penv));
    if (!penv) return NULL;
    penv->env = env;
    penv->owner = owner;
    penv->thread = owner->thread;
    if (napi_add_env_cleanup_hook(env, napi_mbt_promise_env_cleanup, penv) != napi_ok) {
        free(penv);
        return NULL;
    }
    penv->next = napi_mbt_promise_envs;
    napi_mbt_promise_envs = penv;
    napi_mbt_tls_promise_env = penv;
    return penv;
}

static void napi_mbt_async_promise_finalize(void *data) {
    napi_mbt_async_promise_handle *handle = (napi_mbt_async_promise_handle *)data;
    napi_mbt_lock();
    napi_mbt_async_promise *p = handle->promise;
    handle->promise = NULL;
    if (p) {
        p->handle_gone = true;
        if (p->owner_alive && p->penv && napi_mbt_same_thread(p->penv->thread, napi_mbt_thread_self())) {
            if (p->resolve_ref) { (void)napi_delete_reference(p->penv->env, p->resolve_ref); p->resolve_ref = NULL; }
            if (p->reject_ref) { (void)napi_delete_reference(p->penv->env, p->reject_ref); p->reject_ref = NULL; }
            p->settled = true;
            napi_mbt_async_promise_unlink(p);
        }
        if (!p->owner_alive) free(p);
    }
    napi_mbt_unlock();
}

static napi_value napi_mbt_promise_executor_dispose(napi_env env, napi_callback_info info) {
    (void)info;
    napi_value undefined = NULL;
    (void)napi_get_undefined(env, &undefined);
    return undefined;
}

static napi_value napi_mbt_promise_executor(napi_env env, napi_callback_info info) {
    void *previous;
    int entered = napi_mbt_enter(env, &previous);
    if (entered != napi_ok) {
        (void)napi_mbt_throw_status(env, entered, 0, "ERR_NAPI_ENVIRONMENT", "Promise executor environment error");
        return NULL;
    }
    napi_value result = NULL;
    napi_mbt_promise_env *penv = napi_mbt_promise_env_get(env, napi_mbt_active);
    napi_mbt_pending_promise *pending = penv ? penv->pending_promise : NULL;
    if (!pending || pending->captured) {
        (void)napi_mbt_throw_status(env, 1, 1, "ERR_NAPI_PROMISE_EXECUTOR", "Promise executor invoked outside construction");
        napi_mbt_leave(previous);
        return NULL;
    }
    pending->captured = true;
    size_t argc = 2;
    napi_value argv[2] = { NULL, NULL };
    napi_status status = napi_get_cb_info(env, info, &argc, argv, NULL, NULL);
    if (status == napi_ok && argc < 2) status = napi_invalid_arg;
    napi_valuetype resolve_type = napi_undefined, reject_type = napi_undefined;
    if (status == napi_ok) status = napi_typeof(env, argv[0], &resolve_type);
    if (status == napi_ok) status = napi_typeof(env, argv[1], &reject_type);
    if (status == napi_ok && (resolve_type != napi_function || reject_type != napi_function)) status = napi_function_expected;
    if (status == napi_ok) status = napi_create_reference(env, argv[0], 1, &pending->resolve_ref);
    if (status == napi_ok) status = napi_create_reference(env, argv[1], 1, &pending->reject_ref);
    if (status != napi_ok) {
        if (pending->resolve_ref) { (void)napi_delete_reference(env, pending->resolve_ref); pending->resolve_ref = NULL; }
        if (pending->reject_ref) { (void)napi_delete_reference(env, pending->reject_ref); pending->reject_ref = NULL; }
        (void)napi_mbt_throw_status(env, (int)status, 1, "ERR_NAPI_PROMISE_EXECUTOR", "Capturing Promise resolvers");
        napi_mbt_leave(previous);
        return NULL;
    }
    (void)napi_get_undefined(env, &result);
    napi_mbt_leave(previous);
    return result;
}

MOONBIT_FFI_EXPORT napi_mbt_async_promise_handle *napi_mbt_async_promise_new(
    napi_env env, napi_value *promise_out, int32_t *status_out) {
    napi_mbt_async_promise_handle *handle = moonbit_make_external_object(
        napi_mbt_async_promise_finalize, sizeof(*handle));
    handle->promise = NULL;
    if (!napi_mbt_active || napi_mbt_active->env != env || napi_mbt_active->closing) {
        *status_out = 1004;
        return handle;
    }
    napi_mbt_promise_env *penv = napi_mbt_promise_env_get(env, napi_mbt_active);
    if (!penv) { *status_out = (int32_t)napi_generic_failure; return handle; }
    napi_value constructor = NULL, executor = NULL;
    napi_status status = napi_ok;
    bool ctor_cached = penv->promise_ctor_ref != NULL;
    if (ctor_cached) {
        status = napi_get_reference_value(env, penv->promise_ctor_ref, &constructor);
    } else {
        napi_value global = NULL;
        status = napi_get_global(env, &global);
        if (status == napi_ok) status = napi_get_named_property(env, global, "Promise", &constructor);
    }
    if (status == napi_ok) {
        if (penv->promise_executor_ref) {
            status = napi_get_reference_value(env, penv->promise_executor_ref, &executor);
        } else {
            status = napi_create_function(env, "MoonBitPromiseExecutor", NAPI_AUTO_LENGTH, napi_mbt_promise_executor, NULL, &executor);
            if (status == napi_ok) {
                napi_property_descriptor prop = {0};
                prop.utf8name = "dispose";
                prop.method = napi_mbt_promise_executor_dispose;
                status = napi_define_properties(env, executor, 1, &prop);
            }
            if (status == napi_ok) status = napi_create_reference(env, executor, 1, &penv->promise_executor_ref);
        }
    }
    if (status != napi_ok) { *status_out = (int32_t)status; return handle; }
    napi_mbt_pending_promise pending = { NULL, NULL, false };
    napi_mbt_pending_promise *prev_pending = penv->pending_promise;
    penv->pending_promise = &pending;
    status = napi_new_instance(env, constructor, 1, &executor, promise_out);
    penv->pending_promise = prev_pending;
    bool is_promise = false;
    if (status == napi_ok) status = napi_is_promise(env, *promise_out, &is_promise);
    if (status == napi_ok && !is_promise) status = napi_invalid_arg;
    if (status != napi_ok || !pending.resolve_ref || !pending.reject_ref) {
        if (pending.resolve_ref) (void)napi_delete_reference(env, pending.resolve_ref);
        if (pending.reject_ref) (void)napi_delete_reference(env, pending.reject_ref);
        *status_out = status != napi_ok ? (int32_t)status : 1008;
        return handle;
    }
    if (!ctor_cached && !penv->promise_ctor_ref) {
        (void)napi_create_reference(env, constructor, 1, &penv->promise_ctor_ref);
    }
    napi_mbt_async_promise *p = calloc(1, sizeof(*p));
    if (!p) {
        (void)napi_delete_reference(env, pending.resolve_ref);
        (void)napi_delete_reference(env, pending.reject_ref);
        *status_out = (int32_t)napi_generic_failure;
        return handle;
    }
    p->penv = penv;
    p->resolve_ref = pending.resolve_ref;
    p->reject_ref = pending.reject_ref;
    p->owner_alive = true;
    p->next = penv->async_promises;
    if (p->next) p->next->prev = p;
    penv->async_promises = p;
    handle->promise = p;
    *status_out = (int32_t)napi_ok;
    return handle;
}

MOONBIT_FFI_EXPORT int32_t napi_mbt_async_promise_is_settled(napi_mbt_async_promise_handle *handle) {
    return !handle || !handle->promise || handle->promise->settled ? 1 : 0;
}

MOONBIT_FFI_EXPORT void napi_mbt_async_promise_dispose(napi_mbt_async_promise_handle *handle) {
    if (!handle || !handle->promise) return;
    napi_mbt_async_promise *p = handle->promise;
    p->settled = true;
    if (p->owner_alive && p->penv && napi_mbt_same_thread(p->penv->thread, napi_mbt_thread_self())) {
        if (p->resolve_ref) { (void)napi_delete_reference(p->penv->env, p->resolve_ref); p->resolve_ref = NULL; }
        if (p->reject_ref) { (void)napi_delete_reference(p->penv->env, p->reject_ref); p->reject_ref = NULL; }
        napi_mbt_async_promise_unlink(p);
        handle->promise = NULL;
        free(p);
    }
}

MOONBIT_FFI_EXPORT int32_t napi_mbt_async_promise_settle(
    napi_env env, napi_mbt_async_promise_handle *handle, napi_value value, int32_t reject) {
    if (!handle || !handle->promise || handle->promise->settled) return 1009;
    napi_mbt_async_promise *p = handle->promise;
    if (!p->owner_alive || !p->penv || p->penv->env != env || !napi_mbt_active || napi_mbt_active->env != env || napi_mbt_active->closing) {
        return 1004;
    }
    p->settled = true;
    napi_ref resolve_ref = p->resolve_ref;
    napi_ref reject_ref = p->reject_ref;
    p->resolve_ref = NULL;
    p->reject_ref = NULL;
    napi_mbt_async_promise_unlink(p);
    handle->promise = NULL;
    free(p);
    napi_value fn = NULL, receiver = NULL, ignored = NULL;
    napi_status status = napi_get_reference_value(env, reject ? reject_ref : resolve_ref, &fn);
    if (resolve_ref) (void)napi_delete_reference(env, resolve_ref);
    if (reject_ref) (void)napi_delete_reference(env, reject_ref);
    if (status == napi_ok) status = napi_get_undefined(env, &receiver);
    if (status == napi_ok) status = napi_call_function(env, receiver, fn, 1, &value, &ignored);
    return (int32_t)status;
}
MOONBIT_FFI_EXPORT napi_env napi_mbt_current_env(void) {
    return napi_mbt_active ? napi_mbt_active->env : NULL;
}
MOONBIT_FFI_EXPORT int napi_mbt_async_owns(napi_env env) {
    return napi_mbt_active && napi_mbt_active->env == env;
}

MOONBIT_FFI_EXPORT int napi_mbt_promise_then(napi_env env, napi_value promise, napi_value resolve, napi_value reject) {
    napi_value then, result;
    napi_status status = napi_get_named_property(env, promise, "then", &then);
    napi_value args[] = { resolve, reject };
    if (status == napi_ok) status = napi_call_function(env, promise, then, 2, args, &result);
    return (int)status;
}

MOONBIT_FFI_EXPORT int napi_mbt_signal_get(napi_env env, napi_value object, const char *name, napi_value *result) {
    return (int)napi_get_named_property(env, object, name, result);
}

MOONBIT_FFI_EXPORT int napi_mbt_signal_listen(napi_env env, napi_value signal, napi_value listener, int add) {
    napi_value function, event, result, options, once;
    napi_status status = napi_get_named_property(env, signal, add ? "addEventListener" : "removeEventListener", &function);
    if (status == napi_ok) status = napi_create_string_utf8(env, "abort", NAPI_AUTO_LENGTH, &event);
    if (status == napi_ok) status = napi_create_object(env, &options);
    if (status == napi_ok) status = napi_get_boolean(env, true, &once);
    if (status == napi_ok) status = napi_set_named_property(env, options, "once", once);
    napi_value args[] = { event, listener, options };
    if (status == napi_ok) status = napi_call_function(env, signal, function, add ? 3 : 2, args, &result);
    return (int)status;
}

MOONBIT_FFI_EXPORT int napi_mbt_abort_reason(napi_env env, napi_value signal, napi_value *result) {
    napi_status status = napi_get_named_property(env, signal, "reason", result);
    napi_valuetype type;
    if (status == napi_ok) status = napi_typeof(env, *result, &type);
    if (status != napi_ok || type != napi_undefined) return (int)status;
    napi_value code, message, name;
    status = napi_create_string_utf8(env, "ABORT_ERR", NAPI_AUTO_LENGTH, &code);
    if (status == napi_ok) status = napi_create_string_utf8(env, "The operation was aborted", NAPI_AUTO_LENGTH, &message);
    if (status == napi_ok) status = napi_create_error(env, code, message, result);
    if (status == napi_ok) status = napi_create_string_utf8(env, "AbortError", NAPI_AUTO_LENGTH, &name);
    if (status == napi_ok) status = napi_set_named_property(env, *result, "name", name);
    return (int)status;
}
