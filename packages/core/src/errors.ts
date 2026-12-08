export class ArkoError extends Error {
  readonly code: string;

  constructor(code: string, message: string) {
    super(message);
    this.code = code;
    this.name = "ArkoError";
  }
}

export const arkoError = (error: unknown): ArkoError =>
  error instanceof ArkoError
    ? error
    : new ArkoError(String((error as { code?: unknown } | null)?.code ?? "ERR_UNKNOWN"), String((error as { message?: unknown } | null)?.message ?? error));
