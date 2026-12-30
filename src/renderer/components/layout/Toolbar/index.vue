<template>
  <div :class="[$style.toolbar, { [$style.fullscreen]: isFullscreen }, appSetting['common.controlBtnPosition'] == 'left' ? $style.controlBtnLeft : $style.controlBtnRight]">
    <SearchInput />
    <div v-if="appSetting['common.controlBtnPosition'] == 'left'" :class="$style.logo" aria-label="VisonCube">
      <span :class="$style.logoMain">V</span><span :class="$style.logoAccent">C</span>
    </div>
    <ControlBtns v-else />
  </div>
</template>

<script setup>
import { isFullscreen } from '@renderer/store'
import { appSetting } from '@renderer/store/setting'
import ControlBtns from './ControlBtns.vue'
import SearchInput from './SearchInput.vue'

</script>


<style lang="less" module>
@import '@renderer/assets/styles/layout.less';

.toolbar {
  display: flex;
  height: @height-toolbar;
  align-items: center;
  justify-content: space-between;
  padding-left: 15px;
  -webkit-app-region: drag;
  z-index: 2;

  &.fullscreen {
    -webkit-app-region: no-drag;
    .logo {
      display: none;
    }
  }

  &.controlBtnLeft {
    .control {
      display: none;
    }
  }
  &.controlBtnRight {
    justify-content: space-between;
  }
}

.logo {
  box-sizing: border-box;
  padding: 0 @height-toolbar * .4;
  height: @height-toolbar;
  color: var(--color-primary);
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
  color: var(--color-font);
}

.logoAccent {
  font-weight: 600;
  font-style: italic;
  color: var(--color-primary);
  padding-right: 1px;
}

</style>
