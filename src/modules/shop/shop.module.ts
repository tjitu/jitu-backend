import { Module } from '@nestjs/common';
import { ShopController } from './shop.controller';
import { ShopService } from './shop.service';
import { MidtransService } from './services/midtrans.service';
import { AffiliatePricingService } from './services/affiliate-pricing.service';
import { ShopPackageGuard } from './guards/shop-package.guard';

@Module({
  controllers: [ShopController],
  providers: [ShopService, MidtransService, AffiliatePricingService, ShopPackageGuard],
  exports: [MidtransService],
})
export class ShopModule {}
