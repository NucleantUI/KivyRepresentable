'''
Context
=======

.. versionadded:: 1.8.0

.. warning::

    This is experimental and subject to change as long as this warning notice
    is present.

Kivy has a few "global" instances that are used directly by many pieces of the
framework: `Cache`, `Builder`, `Clock`.

TODO: document this module.

'''

__all__ = ('Context', 'ProxyContext', 'register_context',
           'register_shared_context', 'new_context_instance',
           'get_current_context', 'get_default_context')

_contexts = {}
_default_context = None
_context_stack = []


class ProxyContext(object):

    __slots__ = ['_obj']

    def __init__(self, obj):
        object.__init__(self)
        object.__setattr__(self, '_obj', obj)

    def __getattribute__(self, name):
        return getattr(object.__getattribute__(self, '_obj'), name)

    def __delattr__(self, name):
        delattr(object.__getattribute__(self, '_obj'), name)

    def __setattr__(self, name, value):
        setattr(object.__getattribute__(self, '_obj'), name, value)

    def __bool__(self):
        return bool(object.__getattribute__(self, '_obj'))

    def __str__(self):
        return str(object.__getattribute__(self, '_obj'))

    def __repr__(self):
        return repr(object.__getattribute__(self, '_obj'))


class Context(dict):

    def __init__(self, init=False):
        dict.__init__(self)
        self.sandbox = None
        if not init:
            return

        for name in _contexts:
            context = _contexts[name]
            if context['shared']:
                # The instance current where this context is made.
                instance = object.__getattribute__(context['proxy'], '_obj')
            else:
                instance = context['cls'](*context['args'], **context['kwargs'])
            self[name] = instance

    def __enter__(self):
        self.push()
        return self

    def __exit__(self, *largs):
        self.pop()

    def push(self):
        _context_stack.append(self)
        for name, instance in self.items():
            object.__setattr__(_contexts[name]['proxy'], '_obj', instance)

    def pop(self):
        # After popping context from stack. Update proxy's _obj with the
        # instances in effect again: each name's from the innermost context
        # left that has one (an app's context — window_nui — has only some),
        # else the default's.
        _context_stack.pop(-1)
        for name in self:
            object.__setattr__(
                _contexts[name]['proxy'], '_obj', _in_effect(name))


def register_context(name, cls, *args, **kwargs):
    '''Register a new context.
    '''
    instance = cls(*args, **kwargs)
    proxy = ProxyContext(instance)
    _contexts[name] = {
        'cls': cls,
        'args': args,
        'kwargs': kwargs,
        'proxy': proxy,
        'shared': False}
    _default_context[name] = instance
    return proxy


def register_shared_context(name, instance):
    '''Register `instance` as the context `name`. Unlike
    :func:`register_context`, a new :class:`Context` made with `init=True`
    (a :class:`~kivy.uix.sandbox.Sandbox`'s) shares the instance current
    where it is made instead of making its own; a context that wants its own
    puts one in. Kivy's `Window`, `EventLoop` and running `App` are these:
    a host that runs several apps (window_nui) gives each app its own.
    '''
    proxy = ProxyContext(instance)
    _contexts[name] = {
        'cls': None,
        'args': (),
        'kwargs': {},
        'proxy': proxy,
        'shared': True}
    _default_context[name] = instance
    return proxy


def new_context_instance(name):
    '''A new instance of the context `name`, made the way
    :class:`Context` (`init=True`) makes its own.
    '''
    context = _contexts[name]
    return context['cls'](*context['args'], **context['kwargs'])


def get_current_context():
    '''Return the current context.
    '''
    if not _context_stack:
        return _default_context
    return _context_stack[-1]


def _in_effect(name):
    for context in reversed(_context_stack):
        if name in context:
            return context[name]
    return _default_context[name]


def get_default_context():
    '''Return the context in effect when none is pushed: the process's own,
    the one Kivy's instances were made in as it started.
    '''
    return _default_context


_default_context = Context(init=False)
