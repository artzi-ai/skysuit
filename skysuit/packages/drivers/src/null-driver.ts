import type { DisplayInfo, DriverCapabilities, ScreenDriver, Screenshot } from "@skysuit/contracts";
import { DriverUnavailableError } from "@skysuit/contracts";

/**
 * The default adapter: a driver that says NO rather than pretending.
 * Nothing is captured and nothing is clicked until a real driver plugin is
 */
export class NullDriver implements ScreenDriver {
  readonly id = "null";
  readonly capabilities: DriverCapabilities = {
    screenshot: false,
    pointer: false,
    keyboard: false,
    accessibilityTree: false,
    windows: false,
  };

  private refuse(capability: string): never {
    throw new DriverUnavailableError(
      this.id,
      capability,
      "no screen driver wired yet — install a driver plugin under plugins/<name>/plugin.json and set driver.adapter to its id",
    );
  }

  async displays(): Promise<DisplayInfo[]> {
    return [];
  }

  async screenshot(_displayId?: string): Promise<Screenshot> {
    this.refuse("screenshot");
  }

  async movePointer(): Promise<void> {
    this.refuse("pointer");
  }

  async click(): Promise<void> {
    this.refuse("pointer");
  }

  async typeText(): Promise<void> {
    this.refuse("keyboard");
  }

  async key(): Promise<void> {
    this.refuse("keyboard");
  }

  async accessibilityTree(): Promise<never> {
    this.refuse("accessibilityTree");
  }

  async windows(): Promise<never> {
    this.refuse("windows");
  }

  async placeWindow(): Promise<never> {
    this.refuse("windows");
  }
}
