import React from 'react';
import {Composition} from 'remotion';
import {FPS} from './theme';
import {DictationHero, HERO_DURATION} from './teasers/DictationHero';
import {WhoElse, WHO_ELSE_DURATION} from './teasers/WhoElse';

export const Root: React.FC = () => {
  return (
    <>
      <Composition
        id="WhoElse"
        component={WhoElse}
        durationInFrames={WHO_ELSE_DURATION}
        fps={FPS}
        width={1920}
        height={1080}
      />
      <Composition
        id="WhoElseVertical"
        component={WhoElse}
        durationInFrames={WHO_ELSE_DURATION}
        fps={FPS}
        width={1080}
        height={1920}
      />
      <Composition
        id="WhoElseBranded"
        component={WhoElse}
        defaultProps={{branded: true}}
        durationInFrames={WHO_ELSE_DURATION}
        fps={FPS}
        width={1920}
        height={1080}
      />
      <Composition
        id="DictationHero"
        component={DictationHero}
        durationInFrames={HERO_DURATION}
        fps={FPS}
        width={1920}
        height={1080}
      />
    </>
  );
};
