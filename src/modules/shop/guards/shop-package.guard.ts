import { BadRequestException, CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import type { Request } from 'express';
import { PrismaService } from '../../../prisma.service';

@Injectable()
export class ShopPackageGuard implements CanActivate {
  constructor(private readonly prisma: PrismaService) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const request = context.switchToHttp().getRequest<Request>();
    const packageId: unknown = request.params.packageId ?? request.body?.packageId;
    if (typeof packageId !== 'string' || !packageId) {
      throw new BadRequestException('ID paket wajib diisi.');
    }
    const pkg = await this.prisma.tokenPackage.findUnique({ where: { id: packageId } });
    if (!pkg?.isActive || /pass/i.test(pkg.name)) {
      throw new BadRequestException('Paket tidak tersedia. Silakan pilih paket coin.');
    }
    return true;
  }
}
