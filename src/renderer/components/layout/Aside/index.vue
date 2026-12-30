<template>
  <div :class="[$style.aside, { [$style.fullscreen]: isFullscreen }]">
    <ControlBtns v-if="appSetting['common.controlBtnPosition'] == 'left'" />
    <div v-else :class="$style.logo" aria-label="VisonCube">
      <span :class="$style.logoMain">V</span><span :class="$style.logoAccent">C</span>
    </div>
    <NavBar />
  </div>
</template>

<script setup>
import { isFullscreen } from '@renderer/store'
import { appSetting } from '@renderer/store/setting'

import ControlBtns from './ControlBtns.vue'
import NavBar from './NavBar.vue'

</script>


<style lang="less" module>
@import '@renderer/assets/styles/layout.less';

.aside {
  // box-shadow: 0 0 5px rgba(0, 0, 0, .3);
  transition: @transition-normal;
  transition-property: background-color;
  // background-color: @color-theme-sidebar;
  // background-color: @color-aside-background;
  // border-right: 2px solid var(--color-primary);
  -webkit-app-region: drag;
  -webkit-user-select: none;
  display: flex;
  flex-flow: column nowrap;

  &.fullscreen {
    -webkit-app-region: no-drag;
    .logo {
      display: none;
    }
  }
}

.logo {
  box-sizing: border-box;
  padding: 0 13%;
  height: 50px;
  color: var(--color-nav-font);
  flex: none;
  display: flex;
  align-items: center;
  justify-content: center;
  font-family: 'Bodoni MT', 'Didot', 'Palatino Linotype', 'Book Antiqua', 'Georgia', 'Times New Roman', serif;
  font-size: 20px;
  letter-spacing: .04em;
  line-height: 1;
  // -webkit-app-region: no-drag;
}

.logoMain {
  font-weight: 400;
  opacity: .86;
}

.logoAccent {
  font-weight: 600;
  font-style: italic;
  opacity: 1;
  padding-right: 1px;
}

</style>
