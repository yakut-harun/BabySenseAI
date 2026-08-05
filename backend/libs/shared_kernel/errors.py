class DomainError(Exception):
    status_code = 422
    title = "Domain rule violated"

    def __init__(self, detail: str) -> None:
        self.detail = detail
        super().__init__(detail)


class AuthorizationError(DomainError):
    status_code = 403
    title = "Forbidden"


class ConsentRequiredError(DomainError):
    status_code = 403
    title = "Consent required"


class ConcurrencyError(DomainError):
    status_code = 409
    title = "Concurrent modification"
