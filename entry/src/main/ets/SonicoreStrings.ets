import { application } from '@kit.AbilityKit';

export function sonicoreString(resource: Resource, ...args: (string | number)[]): string {
  return application.getApplicationContext().resourceManager.getStringSync(resource.id, ...args);
}
