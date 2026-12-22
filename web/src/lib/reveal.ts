import { nextTick, type Ref } from 'vue'

/** Scrolls the panel as little as it takes to show a result that has just come. */
export async function reveal(element: Readonly<Ref<HTMLElement | null>>, block: ScrollLogicalPosition = 'nearest'): Promise<void> {
  await nextTick()
  element.value?.scrollIntoView({ block })
}
