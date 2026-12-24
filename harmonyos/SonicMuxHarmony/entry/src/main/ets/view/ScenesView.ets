import { AudioPort, RouteState, SceneState } from '../model/SonicMuxModels';

@Component
export struct ScenesView {
  @Prop scenes: SceneState[] = [];
  @Prop ports: AudioPort[] = [];
  @Prop routes: RouteState[] = [];
  @Prop selectedSceneId: string = '';
  @Prop phase: boolean = false;
  @Prop controlEnabled: boolean = false;

  onLoadScene: (sceneId: string) => void = (sceneId: string): void => {};
  onSaveScene: () => void = (): void => {};

  build() {
    Column({ space: 18 }) {
      Row({ space: 10 }) {
        Column({ space: 3 }) {
          Text('SCENES')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor('#D9D6CF')
          Text(`${this.routes.filter((route: RouteState) => route.enabled).length} active routes`)
            .fontSize(10)
            .fontColor('#777B82')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button('SAVE CURRENT')
          .height(40)
          .padding({ left: 12, right: 12 })
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor('#0E0F11')
          .backgroundColor('#F5BD4F')
          .borderRadius(8)
          .enabled(this.controlEnabled)
          .onClick(this.onSaveScene)
      }
      .width('100%')

      ForEach(this.scenes, (scene: SceneState, index: number) => {
        this.SceneCard(scene, index)
      }, (scene: SceneState) => scene.id)
    }
    .width('100%')
  }

  @Builder
  SceneCard(scene: SceneState, index: number) {
    Column({ space: 13 }) {
      Row({ space: 10 }) {
        Column({ space: 4 }) {
          Row({ space: 7 }) {
            Text(scene.name)
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F5F3EE')
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.selectedSceneId === scene.id) {
              Text('ACTIVE')
                .fontSize(8)
                .fontWeight(FontWeight.Bold)
                .fontColor('#0E0F11')
                .padding({ left: 7, right: 7, top: 4, bottom: 4 })
                .borderRadius(6)
                .backgroundColor('#2BD6B4')
                .scale({ x: this.phase ? 1 : 0.94, y: this.phase ? 1 : 0.94 })
                .animation({ duration: 640, curve: Curve.EaseInOut })
            }
          }
          Text(scene.description)
            .fontSize(10)
            .fontColor('#85888F')
            .maxLines(2)
            .lineHeight(15)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(scene.mode.toUpperCase())
          .fontSize(8)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.sceneColor(index))
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      Row({ space: 6 }) {
        ForEach(this.activeRoutes(scene).slice(0, 8), (route: RouteState) => {
          Text('')
            .width(18)
            .height(5)
            .borderRadius(3)
            .backgroundColor(this.routeColor(route))
            .opacity(this.selectedSceneId === scene.id && this.phase ? 1 : 0.62)
            .animation({ duration: 640, curve: Curve.EaseInOut })
        }, (route: RouteState) => `${scene.id}-${route.inputId}-${route.outputId}`)
        if (this.activeRoutes(scene).length > 8) {
          Text(`+${this.activeRoutes(scene).length - 8}`)
            .fontSize(9)
            .fontWeight(FontWeight.Bold)
            .fontColor('#85888F')
        }
      }
      .width('100%')

      Row() {
        Text(`${this.activeRoutes(scene).length} routes`)
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor('#777B82')
        Text(scene.builtIn ? 'BUILT-IN' : 'USER')
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor('#777B82')
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Button(this.selectedSceneId === scene.id ? 'LOADED' : 'LOAD')
          .height(38)
          .padding({ left: 14, right: 14 })
          .fontSize(9)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.selectedSceneId === scene.id ? '#777B82' : '#0E0F11')
          .backgroundColor(this.selectedSceneId === scene.id ? '#25282D' : this.sceneColor(index))
          .borderRadius(7)
          .enabled(this.controlEnabled && this.selectedSceneId !== scene.id)
          .onClick(() => this.onLoadScene(scene.id))
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .borderRadius(8)
    .backgroundColor(this.selectedSceneId === scene.id ? '#202328' : '#181A1E')
    .border({ width: 1, color: this.selectedSceneId === scene.id ? this.sceneColor(index) : '#292C31' })
    .scale({ x: this.selectedSceneId === scene.id ? 1 : 0.99, y: this.selectedSceneId === scene.id ? 1 : 0.99 })
  }

  private routeColor(route: RouteState): string {
    const input = this.ports.find((port: AudioPort) => port.id === route.inputId);
    return input ? input.color : '#777B82';
  }

  private activeRoutes(scene: SceneState): RouteState[] {
    return scene.routes.filter((route: RouteState): boolean => route.enabled);
  }

  private sceneColor(index: number): string {
    const colors = ['#2BD6B4', '#62A9FF', '#8CD56D', '#FF7168', '#F5BD4F'];
    return colors[index % colors.length];
  }
}
