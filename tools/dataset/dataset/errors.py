class DatasetError(Exception):
    pass


class ClientError(DatasetError):
    pass


class RobotsDisallowed(ClientError):
    pass


class PolicyRefused(ClientError):
    pass


class RequestCapReached(ClientError):
    pass


class CircuitOpen(ClientError):
    pass


class HostDenied(PolicyRefused):
    pass


class HostBlocked(CircuitOpen):
    pass


class OfflineMiss(ClientError):
    pass


class HttpStatusError(ClientError):
    def __init__(self, status, url):
        super().__init__("HTTP %s for %s" % (status, url))
        self.status = status
        self.url = url


class NetworkError(ClientError):
    pass


class ResponseTooLarge(ClientError):
    pass


class RetryAfterTooLong(ClientError):
    pass


class RedirectRefused(ClientError):
    pass


class DryRunSkip(ClientError):
    pass


class SourceNotConfigured(DatasetError):
    pass


class SourceLimitExceeded(DatasetError):
    pass


class RestrictedSource(DatasetError):
    pass


class StoreError(DatasetError):
    pass


class PbfError(DatasetError):
    pass
