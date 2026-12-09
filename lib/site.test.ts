import { afterEach, describe, expect, it, vi } from "vitest";
import { getBuildSha } from "./site.ts";

describe("getBuildSha", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
  });

  it("returns the commit the deploy script baked in", () => {
    vi.stubEnv("NEXT_PUBLIC_BUILD_SHA", "4408f98");
    expect(getBuildSha()).toBe("4408f98");
  });

  it("falls back to 'dev' for local builds without a deploy", () => {
    vi.stubEnv("NEXT_PUBLIC_BUILD_SHA", "");
    expect(getBuildSha()).toBe("dev");
  });
});
