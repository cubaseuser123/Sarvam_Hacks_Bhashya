from agent.router import router

_adapter = None


def set_adapter(adapter):
    global _adapter
    _adapter = adapter


def get_adapter():
    return _adapter
