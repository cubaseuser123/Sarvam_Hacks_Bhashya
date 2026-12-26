_adapter = None


def set_adapter(adapter):
    global _adapter
    _adapter = adapter


def get_adapter():
    return _adapter


# why: import router after get_adapter is defined to avoid circular import via agent.bot
from agent.router import router
